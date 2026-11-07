import Foundation

/// How many vents were moved into their rooms on this iPad, for Settings > Diagnostics.
public struct VentMoveCounts: Equatable, Sendable {
    public struct BySource: Equatable, Sendable {
        public var source: VentMoveSource
        public var count: Int
    }

    /// Vents moved in.
    public var total: Int
    /// Fix round 1: vents found outside and left where they were saved.
    public var notMoved: Int
    /// Moves longer than `VentIntoRoomConstants.farMoveMeters`.
    public var far: Int
    /// Moves only, most first; a source with no move is left out.
    public var bySource: [BySource]

    public static let none = VentMoveCounts(total: 0, notMoved: 0, far: 0, bySource: [])

    init(records all: [VentMoveRecord]) {
        let records = all.filter { $0.outcome == .moved }
        notMoved = all.count - records.count
        total = records.count
        far = records.filter(\.far).count
        bySource = VentMoveSource.allCases.compactMap { source in
            let count = records.filter { $0.source == source }.count
            return count > 0 ? BySource(source: source, count: count) : nil
        }
        // Stable: equal counts keep the order of `VentMoveSource`.
        .enumerated().sorted { $0.element.count != $1.element.count ? $0.element.count > $1.element.count : $0.offset < $1.offset }.map(\.element)
    }

    init(total: Int, notMoved: Int, far: Int, bySource: [BySource]) {
        self.total = total
        self.notMoved = notMoved
        self.far = far
        self.bySource = bySource
    }
}

/// Task b85: writes each move into the room's vent-moves.json and a line into the flight recorder. A record
/// that can't be written is logged and never stops a save.
public enum VentMoveRecording {
    /// The app's build number, "unknown" where there is none (the package's tests).
    public static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    }

    static func record(_ moves: [VentIntoRoomMove], source: VentMoveSource, store: any ProjectStoring, projectID: UUID, roomID: UUID, now: Date) async {
        guard !moves.isEmpty else { return }
        let build = appBuild
        let records = moves.map { VentMoveRecord(move: $0, source: source, at: now, appBuild: build) }
        await write(records, store: store, projectID: projectID, roomID: roomID)
    }

    /// What the estimate's own snap still moves (`AirflowVentPlacement.fallbackMoves`), recorded as
    /// "estimate fallback". The same move found again by a later estimate is recorded once.
    public static func recordEstimateFallback(input: AirflowInput, store: any ProjectStoring, projectID: UUID, roomID: UUID, now: Date = Date()) async {
        let moves = AirflowVentPlacement.fallbackMoves(input)
        await record(moves, source: .estimateFallback, store: store, projectID: projectID, roomID: roomID, now: now)
    }

    /// A move found again on open, or by a later estimate, gets no new record and no new line (fix round 1:
    /// opening a room twice logs nothing the second time).
    private static func write(_ records: [VentMoveRecord], store: any ProjectStoring, projectID: UUID, roomID: UUID) async {
        guard !records.isEmpty else { return }
        let logStore = VentMoveLogStorage.logStore(for: store)
        var fresh = records
        if let logStore, let stored = try? await logStore.loadVentMoveLog(projectID: projectID, roomID: roomID) {
            fresh = Array(stored.appending(records).records.dropFirst(stored.records.count))
        }
        guard !fresh.isEmpty else { return }
        for record in fresh {
            AppLog.record("hvac", record.recorderLine)
        }
        guard let logStore else { return }
        do {
            try await logStore.appendVentMoves(fresh, projectID: projectID, roomID: roomID)
        } catch {
            AppLog.hvac.error("vent-moves.json could not be written: \(String(describing: error), privacy: .public)")
            AppLog.record("hvac", "vent moves not recorded room=\(roomID.uuidString.prefix(8)) count=\(fresh.count)")
        }
    }

    /// Every room's moves on this iPad, counted for Settings > Diagnostics. A room whose log can't be read
    /// counts nothing.
    public static func counts(store: any ProjectStoring) async -> VentMoveCounts {
        guard let logStore = VentMoveLogStorage.logStore(for: store),
              let projects = try? await store.listProjects() else { return .none }
        var records: [VentMoveRecord] = []
        for project in projects {
            for room in (try? await store.roomSummaries(projectID: project.id)) ?? [] {
                records += (try? await logStore.loadVentMoveLog(projectID: project.id, roomID: room.id))?.records ?? []
            }
        }
        return VentMoveCounts(records: records)
    }
}
