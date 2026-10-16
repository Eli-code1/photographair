import Foundation

/// Where a room's change log of door, window, and room-wide states is kept. A separate protocol, so
/// `ProjectStoring` and every store written against it stay as they are.
public protocol OpeningStateLogStoring: Sendable {
    /// An empty log when the room has none yet.
    func loadOpeningStateLog(projectID: UUID, roomID: UUID) async throws -> OpeningStateLog
    /// Refuses a log that is not the stored one with entries added at the end (append only), so an
    /// older copy held by some screen can never wipe out entries another screen added. The refusal is
    /// `OpeningStateLogError.entriesWouldBeLost`, which `OpeningStateEditor` answers by reading again.
    func saveOpeningStateLog(_ log: OpeningStateLog, projectID: UUID) async throws
}

public enum OpeningStateLogStorage {
    /// The store's log support, nil for a store that has none (a test double).
    public static func logStore(for store: any ProjectStoring) -> (any OpeningStateLogStoring)? {
        ProjectStoreUnwrapping.innermost(store) as? any OpeningStateLogStoring
    }
}

extension ProjectStore: OpeningStateLogStoring {
    public func loadOpeningStateLog(projectID: UUID, roomID: UUID) async throws -> OpeningStateLog {
        try prepare()
        let directory = try requireRoom(projectID: projectID, roomID: roomID)
        let url = directory.appendingPathComponent(OpeningStateLog.fileName)
        guard let log = try disk.readIfPresent(OpeningStateLog.self, from: url) else { return OpeningStateLog(roomID: roomID) }
        guard log.roomID == roomID else { throw PersistenceError.corruptFile(file: OpeningStateLog.fileName) }
        return log
    }

    public func saveOpeningStateLog(_ log: OpeningStateLog, projectID: UUID) async throws {
        let stored = try await loadOpeningStateLog(projectID: projectID, roomID: log.roomID)
        guard log.isAppendOnlyExtension(of: stored) else {
            throw OpeningStateLogError.entriesWouldBeLost
        }
        let directory = try requireRoom(projectID: projectID, roomID: log.roomID)
        try files.writeAtomically(log, to: directory.appendingPathComponent(OpeningStateLog.fileName))
        refreshManifest(projectID)
    }
}
