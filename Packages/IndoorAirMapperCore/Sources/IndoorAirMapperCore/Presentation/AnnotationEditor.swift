import Foundation

/// The single place where a room's annotations are changed and saved (spec §94). One instance
/// per open room. Every mutating method loads the current annotations if needed, applies one
/// change, and saves immediately, so nothing is lost if the app is force-quit between edits.
///
/// `current` only ever reflects the last state that was successfully written to `store`: a
/// mutating method builds its candidate state locally and only commits it to `current` after
/// `store.saveAnnotations` returns without throwing, so a failed save leaves `current` exactly
/// as it was (spec §95, Review Focus 1's spirit applied to in-memory state).
///
/// Actors are reentrant at every `await`, including `await store.saveAnnotations` inside
/// `persist`. Without the gate below, two overlapping edits (for example two SwiftUI actions
/// firing close together) could both read the same `loaded` snapshot before either finished
/// saving, and the second save would silently overwrite the first, losing the first edit with
/// no error. `withExclusiveAccess` closes that window: every mutating method, and `load()`, runs
/// its whole body (load if needed, mutate, save, commit or roll back) through this single gate,
/// so edit N+1 cannot start reading state until edit N has fully finished.
public actor AnnotationEditor {
    // Not `private`: the per-kind extensions in AnnotationEditor+*.swift need these, and Swift's
    // `private` is file scoped, not type scoped. `internal` (the default) still keeps them out of
    // the module's public API.
    let store: any ProjectStoring
    let projectID: UUID
    let roomID: UUID
    private var loaded: RoomAnnotations?
    /// Task 133: the file as it was last read, before `HandPlacedFrame` moved anything, so `load` can tell whether to
    /// save it in the scan's frame.
    private var lastReadFromTheFile: RoomAnnotations?
    /// Task 53: true while the AR session of the room was started from the map saved with its
    /// scan. Positions placed in AR then say so in their provenance (`markedForTheVisit`).
    public private(set) var placesAfterRelocalization = false

    // The exclusive-access gate, a FIFO async mutex. Audit H11: shared by every editor of the room
    // (`RoomEditGate`), so two screens' editors take turns too.
    private let gate: RoomEditGate

    public init(store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
        gate = RoomEditGate.shared(projectID: projectID, roomID: roomID)
    }

    public func setPlacesAfterRelocalization(_ value: Bool) {
        placesAfterRelocalization = value
    }

    /// Task 118 (the flow audit's M2): how the frame of the session is lined up now, kept with every position taken with
    /// the camera from now on (`AnnotationProvenance.frameAlignment`). Nil before any position check.
    public private(set) var frameAlignment: FrameAlignmentRecord?

    public func setFrameAlignment(_ record: FrameAlignmentRecord?) {
        frameAlignment = record
    }

    /// The provenance as it is stored for a position taken now: an AR position of a visit that
    /// came back with the saved map says so, every other position does not.
    func markedForTheVisit(_ provenance: AnnotationProvenance) -> AnnotationProvenance {
        var marked = provenance
        marked.placedAfterRelocalization = placesAfterRelocalization && provenance.placementMethod == .lidarRaycast ? true : nil
        marked.frameAlignment = provenance.placementMethod == .lidarRaycast ? frameAlignment : nil
        return marked
    }

    @discardableResult
    public func load() async throws -> RoomAnnotations {
        try await withExclusiveAccess {
            let annotations = try await performLoad()
            // Task 133: a file whose hand-placed positions were on the saved model's numbers, in a room with a scan
            // frame offset, is saved once in the scan's frame (`HandPlacedFrame`).
            if let read = lastReadFromTheFile, HandPlacedFrame.movedAPosition(from: read, to: annotations) {
                do {
                    try await persist(annotations)
                    AppLog.persistence.info("Hand placed positions moved into the scan's frame, room \(self.roomID.uuidString, privacy: .public)")
                } catch {
                    AppLog.persistence.error("Hand placed positions not saved in the scan's frame, room \(self.roomID.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            // Task b85: a vent saved outside the room model is moved into it when the room is opened.
            return await movingVentsIntoRoom(annotations)
        }
    }

    /// Empty annotations before the first `load()`. Real UI always calls `load()` first; this
    /// default only matters to callers that mutate before loading, which `ensureLoaded()` handles
    /// by loading the real state from the store rather than starting from empty.
    public var current: RoomAnnotations {
        loaded ?? RoomAnnotations(roomID: roomID)
    }

    /// Every mutating method starts here (from inside its own `withExclusiveAccess` body) instead
    /// of reading `current` directly, so an edit always starts from the saved state and never
    /// overwrites existing annotations with an empty set. Audit H11: it reads the file every time,
    /// inside the room's gate, so what another editor of the room saved since is kept. Calls
    /// `performLoad()` directly, never the public `load()`, so it never re-enters the gate that its
    /// caller is already holding.
    func ensureLoaded() async throws -> RoomAnnotations {
        try await performLoad()
    }

    private func performLoad() async throws -> RoomAnnotations {
        let read = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        lastReadFromTheFile = read
        // Task 133: every edit starts from the file with its hand-placed positions in the scan's frame, so whatever is
        // saved next is marked and in one frame (`HandPlacedFrame`). Unchanged in a room without an offset.
        let offset = read.handPlacedInTheScansFrame == true ? nil : await store.loadScanAlignment(projectID: projectID, roomID: roomID)?.scanFrameOffset
        let annotations = HandPlacedFrame.inTheScansFrame(read, offset: offset)
        loaded = annotations
        return annotations
    }

    /// Saves to the store and only then updates the in-memory snapshot, so a throwing save
    /// leaves `current` at the last state that was actually written to disk.
    func persist(_ annotations: RoomAnnotations) async throws {
        // Audit TEST-9: what the disk can't save (a size or a measured value that isn't a number) is refused here, on
        // every store, with a reason, before anything is written. The disk store would throw only at the write.
        do {
            _ = try JSONCoding.encoder().encode(annotations)
        } catch {
            throw PersistenceError.invalidData(reason: "a size or a measured value isn't a number")
        }
        let before = loaded
        try await store.saveAnnotations(annotations, projectID: projectID)
        loaded = annotations
        // Audit PLACE-6: a saved estimate of the air movement no longer matches changed vents or doors. Review in 3D
        // works a new one out after its own edits.
        if let before, AirflowEstimateExpiry.changesAirflow(from: before, to: annotations) {
            await AirflowEstimateExpiry.clear(store: store, projectID: projectID, roomID: roomID)
        }
    }

    /// Runs `body` to completion before any other call to `withExclusiveAccess` (from any mutating
    /// method, or from `load()`) can start. Every public mutator wraps its entire body in this,
    /// so "load if needed, mutate, save, commit or roll back" always happens as one atomic step
    /// from the point of view of other callers, regardless of how many `await`s it contains.
    func withExclusiveAccess<T>(_ body: () async throws -> T) async throws -> T {
        await gate.acquire()
        defer { gate.release() }
        return try await body()
    }

    /// An empty or whitespace-only value is stored as nil, for every optional text field
    /// (sampler type, cartridge ID, notes).
    static func nilIfBlank(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func notFound(_ kind: String) -> PersistenceError {
        .itemGone(kind)
    }
}
