import ARKit
import Foundation
import IndoorAirMapperCore
import Metal

/// Task 129 (F1 of the AR testing plan): saves level-points.json, the measured points of level surfaces, next to the
/// room. The rules are in the package (`LevelPoints`, `LevelPointsSaveRule`, `LevelPointsSaving`); this only copies
/// ARKit's mesh anchors into plain numbers on the main actor and hands them over. Working out the points and writing the
/// file run in the background. Nothing here runs, pauses or changes the session (docs/AR-SESSION-RULES.md).
///
/// RoomPlan's own configuration makes no mesh during a capture (task 10's device logs: no mesh anchors until the
/// annotation configuration runs after the scan). So the scan's end takes what the mesh holds a few seconds after the
/// capture, and the close of the scan's camera screen takes it again, when the person has looked around more.
@MainActor
enum LevelPointsRecorder {
    static func save(at moment: LevelPointsSaveMoment, sessionManager: ARSessionManager, store: any ProjectStoring,
                     projectID: UUID, roomID: UUID) {
        let started = ProcessInfo.processInfo.systemUptime
        // The frame is read once, inside this function, and not kept (rules 8 and 8a).
        let anchors = (sessionManager.currentFrameWhileRunning?.anchors ?? []).compactMap { $0 as? ARMeshAnchor }
        if let reason = LevelPointsSaveRule.skipBeforeReading(
            session: sessionManager.worldMapSession, frameHeld: sessionManager.isFrameVerified(for: roomID), meshAnchorCount: anchors.count
        ) {
            AppLog.record("scan", LevelPointsSaveRule.skipLine(reason, moment: moment, meshAnchorCount: anchors.count))
            return
        }
        let meshes = anchors.map(mesh(of:))
        let mainThreadSeconds = ProcessInfo.processInfo.systemUptime - started
        let generation = sessionManager.scanGeneration
        let anchorCount = anchors.count
        Task.detached(priority: .utility) {
            let line = await LevelPointsSaving.save(
                meshes, meshAnchorCount: anchorCount, moment: moment, store: store, projectID: projectID, roomID: roomID,
                at: Date(), mainThreadSeconds: mainThreadSeconds,
                // A new scan or a come back of a room began meanwhile: these points belong to no scan on disk any more.
                stillCurrent: { await MainActor.run { sessionManager.scanGeneration == generation } }
            )
            AppLog.record("scan", line)
        }
    }

    private static func mesh(of anchor: ARMeshAnchor) -> LevelPointsMesh {
        let geometry = anchor.geometry
        return LevelPointsMesh(
            transform: anchor.transform,
            vertices: vectors(of: geometry.vertices),
            normals: vectors(of: geometry.normals),
            faces: indices(of: geometry.faces)
        )
    }

    /// ARKit gives three floats per vector, packed (`.float3`); anything else is read as no vectors.
    private static func vectors(of source: ARGeometrySource) -> [SIMD3<Float>] {
        guard source.format == .float3, source.componentsPerVector == 3, source.stride >= 12 else { return [] }
        let base = source.buffer.contents().advanced(by: source.offset)
        return (0..<source.count).map { index in
            let floats = base.advanced(by: index * source.stride).assumingMemoryBound(to: Float.self)
            return SIMD3(floats[0], floats[1], floats[2])
        }
    }

    private static func indices(of element: ARGeometryElement) -> [UInt32] {
        guard element.indexCountPerPrimitive == 3 else { return [] }
        let total = element.count * 3
        let base = element.buffer.contents()
        switch element.bytesPerIndex {
        case 4:
            return Array(UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt32.self), count: total))
        case 2:
            let shorts = base.assumingMemoryBound(to: UInt16.self)
            return (0..<total).map { UInt32(shorts[$0]) }
        default:
            return []
        }
    }
}
