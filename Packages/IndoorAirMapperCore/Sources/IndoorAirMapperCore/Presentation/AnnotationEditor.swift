import Foundation

/// The single place where a room's annotations are changed and saved (spec §94). One instance
/// per open room. Every mutating method loads the current annotations if needed, applies one
/// change, and saves immediately, so nothing is lost if the app is force-quit between edits.
///
/// `current` only ever reflects the last state that was successfully written to `store`: a
/// mutating method builds its candidate state locally and only commits it to `current` after
/// `store.saveAnnotations` returns without throwing, so a failed save leaves `current` exactly
/// as it was (spec §95, Review Focus 1's spirit applied to in-memory state).
public actor AnnotationEditor {
    // Not `private`: the per-kind extensions in AnnotationEditor+*.swift need these, and Swift's
    // `private` is file scoped, not type scoped. `internal` (the default) still keeps them out of
    // the module's public API.
    let store: any ProjectStoring
    let projectID: UUID
    let roomID: UUID
    private var loaded: RoomAnnotations?

    public init(store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
    }

    @discardableResult
    public func load() async throws -> RoomAnnotations {
        let annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        loaded = annotations
        return annotations
    }

    /// Empty annotations before the first `load()`. Real UI always calls `load()` first; this
    /// default only matters to callers that mutate before loading, which `ensureLoaded()` handles
    /// by loading the real state from the store rather than starting from empty.
    public var current: RoomAnnotations {
        loaded ?? RoomAnnotations(roomID: roomID)
    }

    /// Every mutating method starts here instead of reading `current` directly, so an edit that
    /// arrives before an explicit `load()` call loads the real saved state first and never
    /// overwrites existing annotations with an empty set.
    func ensureLoaded() async throws -> RoomAnnotations {
        if let loaded { return loaded }
        return try await load()
    }

    /// Saves to the store and only then updates the in-memory snapshot, so a throwing save
    /// leaves `current` at the last state that was actually written to disk.
    func persist(_ annotations: RoomAnnotations) async throws {
        try await store.saveAnnotations(annotations, projectID: projectID)
        loaded = annotations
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
