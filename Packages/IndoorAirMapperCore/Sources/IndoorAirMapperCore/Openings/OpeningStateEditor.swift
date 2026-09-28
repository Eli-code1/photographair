import Foundation

/// The single place where a room's change log is added to. One instance per open screen.
///
/// Every `record` reads the stored log, appends one entry, and writes the whole file atomically.
/// `current` only changes after the write succeeded, so a failed write leaves both the file and
/// `current` as they were. Calls run one after the other (an actor is reentrant at every `await`,
/// so without the gate two overlapping calls could both append to the same old copy).
public actor OpeningStateEditor {
    private let store: any OpeningStateLogStoring
    private let projectID: UUID
    private let roomID: UUID
    private var loaded: OpeningStateLog?
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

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
            // Always from the store, so entries another screen added since are kept.
            var log = try await store.loadOpeningStateLog(projectID: projectID, roomID: roomID)
            let newEntries = try make(log)
            guard !newEntries.isEmpty else {
                loaded = log
                return []
            }
            for entry in newEntries { log = try log.appending(entry) }
            try await store.saveOpeningStateLog(log, projectID: projectID)
            loaded = log
            return newEntries
        }
    }

    private func exclusively<T>(_ body: () async throws -> T) async throws -> T {
        if isBusy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            isBusy = true
        }
        defer {
            if waiters.isEmpty { isBusy = false } else { waiters.removeFirst().resume() }
        }
        return try await body()
    }
}
