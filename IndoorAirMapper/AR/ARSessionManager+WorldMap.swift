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
        var failure: String?
    }

    /// Asks the session for its map of the room and archives it (`NSKeyedArchiver` with secure
    /// coding, as Apple's `ARWorldMap` documentation shows). Call at the end of a scan, after the
    /// room model was saved and the frame was put back onto the marker, and before the capture
    /// is let go. The marker anchor is an anchor of the session, so the map carries it, and with
    /// it the origin of the scan. Nil when there is no map: the scan goes on without one.
    ///
    /// At the end of a scan the map is taken whatever the mapping status is (`WorldMapSaveRule`).
    /// The record says it. At the other moments (the status improved while a camera screen shows,
    /// the camera screen closes) only the session of the scan takes it, and only as the rule says
    /// (`WorldMapSaveRule.decision(at:session:frame:kept:now:)`). A come back never takes it.
    func takeWorldMap(for roomID: UUID, at moment: WorldMapSaveMoment = .endOfScan) async -> TakenWorldMap? {
        guard activeRoomID == roomID, isCameraLive else {
            AppLog.record("ar", "world map not taken: the session does not run for this room \(sessionDescription)")
            return nil
        }
        let status = currentMappingStatus
        let sessionKind = worldMapSession
        let decision = worldMapDecision(at: moment)
        guard decision.saves else {
            recordWorldMapNotSaved(at: moment)
            return nil
        }
        let started = ProcessInfo.processInfo.systemUptime
        let markerName = Self.markerName
        // Closing the camera takes priority over keeping a last optional map. Leave time
        // within the five-second wait that the next camera screen gives the close.
        let timeLimit: Duration = moment == .cameraScreenClosed ? .seconds(3) : .seconds(10)
        let deadline = ContinuousClock.now + timeLimit
        let expired = ArchivedMap(failure: "ARKit did not return the world map in time")
        let (maps, completion) = AsyncStream<ArchivedMap>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let timeout = Task {
            do {
                try await Task.sleep(until: deadline, clock: .continuous)
            } catch {
                return
            }
            completion.yield(expired)
            completion.finish()
        }
        defer {
            timeout.cancel()
            completion.finish()
        }
        // Apple: the handler is called on the session's delegate queue, the main queue when it
        // has none. The app sets no queue, but RoomPlan, whose delegate holds the place at the end
        // of a scan, might. So the handler touches only values that are safe on any queue.
        session.getCurrentWorldMap { map, error in
            defer { completion.finish() }
            guard ContinuousClock.now < deadline else {
                completion.yield(expired)
                return
            }
            guard let map else {
                completion.yield(ArchivedMap(failure: error.map { String(describing: $0) } ?? "no map"))
                return
            }
            guard map.anchors.contains(where: { $0.name == markerName }) else {
                completion.yield(ArchivedMap(failure: "the world map has no scan origin marker"))
                return
            }
            do {
                let data = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
                let archived = ArchivedMap(data: data, anchorCount: map.anchors.count)
                completion.yield(ContinuousClock.now < deadline ? archived : expired)
            } catch {
                completion.yield(ArchivedMap(failure: String(describing: error)))
            }
        }
        var results = maps.makeAsyncIterator()
        guard let archived = await results.next(), !Task.isCancelled else { return nil }
        let seconds = ProcessInfo.processInfo.systemUptime - started
        guard let data = archived.data else {
            AppLog.record("ar", "world map not taken after \(String(format: "%.2f", seconds)) s: \(archived.failure ?? "unknown")")
            return nil
        }
        let record = WorldMapRecord(
            roomID: roomID, savedAt: Date(), mappingStatus: status, bytes: data.count,
            anchorCount: archived.anchorCount, includesTheMarker: true, secondsToGetTheMap: seconds,
            savedOn: moment, session: sessionKind
        )
        AppLog.record("ar", record.recordLine + " goodForComingBack=\(decision.isGoodForComingBack)")
        return TakenWorldMap(data: data, record: record)
    }

    /// Reads a saved map back. The scan origin marker is needed to find the room again.
    static func loadWorldMap(from url: URL) -> ARWorldMap? {
        guard let data = try? Data(contentsOf: url),
              let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data),
              map.anchors.contains(where: { $0.name == markerName }) else { return nil }
        return map
    }
}
