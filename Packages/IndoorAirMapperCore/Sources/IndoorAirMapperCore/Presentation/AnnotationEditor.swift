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
    /// Task 53: true while the AR session of the room was started from the map saved with its
    /// scan. Positions placed in AR then say so in their provenance (`markedForTheVisit`).
    public private(set) var placesAfterRelocalization = false

    // The exclusive-access gate: `isEditing` is true while some edit's body is running, and
    // `gateWaiters` holds the continuations for edits that arrived while it was busy, in arrival
    // order (a simple FIFO async mutex built from actor isolation, not from a system lock).
    private var isEditing = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []

    public init(store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
    }

    public func setPlacesAfterRelocalization(_ value: Bool) {
        placesAfterRelocalization = value
    }

    /// The provenance as it is stored for a position taken now: an AR position of a visit that
    /// came back with the saved map says so, every other position does not.
    func markedForTheVisit(_ provenance: AnnotationProvenance) -> AnnotationProvenance {
        var marked = provenance
        marked.placedAfterRelocalization = placesAfterRelocalization && provenance.placementMethod == .lidarRaycast ? true : nil
        return marked
    }

    @discardableResult
    public func load() async throws -> RoomAnnotations {
        try await withExclusiveAccess {
            // Task b85: a vent saved outside the room model is moved into it when the room is opened.
            await movingVentsIntoRoom(try await performLoad())
        }
    }

    /// Empty annotations before the first `load()`. Real UI always calls `load()` first; this
    /// default only matters to callers that mutate before loading, which `ensureLoaded()` handles
    /// by loading the real state from the store rather than starting from empty.
    public var current: RoomAnnotations {
        loaded ?? RoomAnnotations(roomID: roomID)
    }

    /// Every mutating method starts here (from inside its own `withExclusiveAccess` body) instead
    /// of reading `current` directly, so an edit that arrives before an explicit `load()` call
    /// loads the real saved state first and never overwrites existing annotations with an empty
    /// set. Calls `performLoad()` directly, never the public `load()`, so it never re-enters the
    /// gate that its caller is already holding.
    func ensureLoaded() async throws -> RoomAnnotations {
        if let loaded { return loaded }
        return try await performLoad()
    }

    private func performLoad() async throws -> RoomAnnotations {
        let annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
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
        try await store.saveAnnotations(annotations, projectID: projectID)
        loaded = annotations
    }

    /// Runs `body` to completion before any other call to `withExclusiveAccess` (from any mutating
    /// method, or from `load()`) can start. Every public mutator wraps its entire body in this,
    /// so "load if needed, mutate, save, commit or roll back" always happens as one atomic step
    /// from the point of view of other callers, regardless of how many `await`s it contains.
    func withExclusiveAccess<T>(_ body: () async throws -> T) async throws -> T {
        await acquireGate()
        defer { releaseGate() }
        return try await body()
    }

    private func acquireGate() async {
        if !isEditing {
            isEditing = true
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            gateWaiters.append(continuation)
        }
    }

    private func releaseGate() {
        if gateWaiters.isEmpty {
            isEditing = false
        } else {
            // Ownership of the gate passes directly to the next waiter without ever setting
            // `isEditing` back to false, so a third edit arriving in between cannot slip in ahead
            // of one that was already queued (this keeps the gate strictly FIFO).
            let next = gateWaiters.removeFirst()
            next.resume()
        }
    }

    /// An empty or whitespace-only value is stored as nil, for every optional text field
    /// (sampler type, cartridge ID, notes).
    static func nilIfBlank(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func notFound(_ kind: String) -> PersistenceError {
        .invalidData(reason: "the \(kind) could not be found.")
    }
}
