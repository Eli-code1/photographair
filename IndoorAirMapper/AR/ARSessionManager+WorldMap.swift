import ARKit
import Foundation
import IndoorAirMapperCore

/// Task 53: ARKit's map of the room, saved with the scan, so that "Annotate in AR" can find the
/// room again on a later visit (docs/AR-SESSION-RULES.md, "Coming back to a room").
extension ARSessionManager {
    /// What `takeWorldMap(for:)` hands back: the archived map and what is known about it.
    struct TakenWorldMap: Sendable {
        var data: Data
        var record: WorldMapRecord
    }

    /// What ARKit handed over, archived at once, so nothing of ARKit leaves the main queue.
    private struct ArchivedMap: Sendable {
        var data: Data?
        var anchorCount = 0
        var includesTheMarker = false
        var failure: String?
    }

    /// Asks the session for its map of the room and archives it (`NSKeyedArchiver` with secure
    /// coding, as Apple's `ARWorldMap` documentation shows). Call at the end of a scan, after the
    /// room model was saved and the frame was put back onto the marker, and before the capture
    /// is let go. The marker anchor is an anchor of the session, so the map carries it, and with
    /// it the origin of the scan. Nil when there is no map: the scan goes on without one.
    ///
    /// At the end of a scan the map is taken whatever the mapping status is (`WorldMapSaveRule`).
    /// The record says it. Task 80: at the other moments (the status improved while a camera
    /// screen shows, the camera screen closes) the map is taken only when it is better than,
    /// or as good as, the kept one (`WorldMapSaveRule.decision(at:kept:now:)`).
    func takeWorldMap(for roomID: UUID, at moment: WorldMapSaveMoment = .endOfScan) async -> TakenWorldMap? {
        guard activeRoomID == roomID, isCameraLive else {
            AppLog.record("ar", "world map not taken: the session does not run for this room \(sessionDescription)")
            return nil
        }
        let status = currentMappingStatus
        let decision = WorldMapSaveRule.decision(at: moment, kept: keptWorldMap?.mappingStatus, now: status)
        guard decision.saves else {
            AppLog.record("ar", "world map not taken at \(moment.rawValue): status=\(status.rawValue) kept=\(keptWorldMap?.mappingStatus.rawValue ?? "none")")
            return nil
        }
        let started = ProcessInfo.processInfo.systemUptime
        let markerName = Self.markerName
        // Apple: the handler is called on the session's delegate queue, the main queue when it
        // has none. The delegate (`AppLifeRecorder`) sets no queue.
        let archived: ArchivedMap = await withCheckedContinuation { continuation in
            session.getCurrentWorldMap { map, error in
                guard let map else {
                    continuation.resume(returning: ArchivedMap(failure: error.map { String(describing: $0) } ?? "no map"))
                    return
                }
                do {
                    let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                    continuation.resume(returning: ArchivedMap(
                        data: data,
                        anchorCount: map.anchors.count,
                        includesTheMarker: map.anchors.contains { $0.name == markerName }
                    ))
                } catch {
                    continuation.resume(returning: ArchivedMap(failure: String(describing: error)))
                }
            }
        }
        let seconds = ProcessInfo.processInfo.systemUptime - started
        guard let data = archived.data else {
            AppLog.record("ar", "world map not taken after \(String(format: "%.2f", seconds)) s: \(archived.failure ?? "unknown")")
            return nil
        }
        let record = WorldMapRecord(
            roomID: roomID, savedAt: Date(), mappingStatus: status, bytes: data.count,
            anchorCount: archived.anchorCount, includesTheMarker: archived.includesTheMarker, secondsToGetTheMap: seconds,
            savedOn: moment
        )
        AppLog.record("ar", record.recordLine + " goodForComingBack=\(decision.isGoodForComingBack)")
        return TakenWorldMap(data: data, record: record)
    }

    /// Reads a saved map back. Nil when the file cannot be read or is no world map.
    static func loadWorldMap(from url: URL) -> ARWorldMap? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }
}
