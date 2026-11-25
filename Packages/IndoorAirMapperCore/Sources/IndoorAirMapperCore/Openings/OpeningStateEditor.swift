import Foundation

/// The single place where a room's change log is added to. One instance per open screen.
///
/// Every `record` reads the stored log, appends, and writes the whole file atomically. `current`
/// only changes after the write succeeded, so a failed write leaves both the file and `current` as
/// they were.
///
/// Two screens of one room (the review and the room screen) each have an editor. All editors share
/// one gate per room, so their reads and writes run one after the other; without it both could read
/// the same stored log and the second write would be refused. As a second line, a write refused
/// because entries were added in between is read, appended, and written again, three tries in all.
public actor OpeningStateEditor {
    private let store: any OpeningStateLogStoring
    private let projectID: UUID
    private let roomID: UUID
    private var loaded: OpeningStateLog?
    static let attempts = 3

    public init(store: any OpeningStateLogStoring, projectID: UUID, roomID: UUID) {
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
    }

    /// Empty before the first successful `load` or `record`.
    public var current: OpeningStateLog { loaded ?? OpeningStateLog(roomID: roomID) }

    @discardableResult
    public func load() async throws -> OpeningStateLog {
        try await exclusively {
            let log = try await store.loadOpeningStateLog(projectID: projectID, roomID: roomID)
            loaded = log
            return log
        }
    }

    public func record(_ entry: OpeningStateLogEntry) async throws {
        try await record([entry])
    }

    /// Several entries in one write, all or nothing.
    public func record(_ newEntries: [OpeningStateLogEntry]) async throws {
        guard !newEntries.isEmpty else { return }
        try await record(making: { _ in newEntries })
    }

    /// Entries made from the freshly read stored log, all written in one go. Nothing is written
    /// when `make` returns none.
    @discardableResult
    public func record(making make: @Sendable (OpeningStateLog) throws -> [OpeningStateLogEntry]) async throws -> [OpeningStateLogEntry] {
        try await exclusively {
            var attempt = 1
            while true {
                // Always from the store, so entries another screen added since are kept.
                var log = try await store.loadOpeningStateLog(projectID: projectID, roomID: roomID)
                let newEntries = try make(log)
                guard !newEntries.isEmpty else {
                    loaded = log
                    return []
                }
                for entry in newEntries { log = try log.appending(entry) }
                do {
                    try await store.saveOpeningStateLog(log, projectID: projectID)
                } catch OpeningStateLogError.entriesWouldBeLost where attempt < Self.attempts {
                    attempt += 1
                    continue
                }
                loaded = log
                // Audit PLACE-6: a saved estimate of the air movement was made with the doors as they were.
                if let projects = store as? any ProjectStoring {
                    await AirflowEstimateExpiry.clear(store: projects, projectID: projectID, roomID: roomID)
                }
                return newEntries
            }
        }
    }

    private func exclusively<T>(_ body: () async throws -> T) async throws -> T {
        await OpeningStateRoomGates.shared.acquire(roomID)
        do {
            let result = try await body()
            await OpeningStateRoomGates.shared.release(roomID)
            return result
        } catch {
            await OpeningStateRoomGates.shared.release(roomID)
            throw error
        }
    }
}

/// One first come, first served gate per room, shared by every `OpeningStateEditor` in the app.
/// Keyed by the room id, which is unique across projects and stores.
actor OpeningStateRoomGates {
    static let shared = OpeningStateRoomGates()
    private var busy: Set<UUID> = []
    private var waiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    func acquire(_ roomID: UUID) async {
        guard busy.contains(roomID) else {
            busy.insert(roomID)
            return
        }
        await withCheckedContinuation { waiters[roomID, default: []].append($0) }
    }

    /// Hands the gate straight to the next waiter, so nobody arriving in between can slip ahead.
    func release(_ roomID: UUID) {
        guard var queue = waiters[roomID], !queue.isEmpty else {
            busy.remove(roomID)
            return
        }
        let next = queue.removeFirst()
        waiters[roomID] = queue.isEmpty ? nil : queue
        next.resume()
    }
}
