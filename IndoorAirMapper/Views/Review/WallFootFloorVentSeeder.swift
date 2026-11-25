#if DEBUG
import Foundation
import IndoorAirMapperCore

/// Task 103, `-seedWallFootFloorVent` (debug builds): the demo classroom's second supply vent moved onto the floor
/// at the foot of the east wall under the window, its middle a few millimeters behind the wall, as the scan can save
/// a floor register that runs along a wall. Made-up numbers of the same shape as the owner's room (never his), so the
/// screen tests of Review in 3D see a vent that sits half under a wall without a scan.
@MainActor
enum WallFootFloorVentSeeder {
    static let launchArgument = "-seedWallFootFloorVent"
    /// The register's middle, behind the east wall's plane (x = 4) by this much.
    static let behindWallMeters: Float = 0.006

    static func seedIfRequested(arguments: [String], store: any ProjectStoring) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            guard let project = try await store.listProjects().first(where: { $0.project.name == DemoClassroom.projectName })?.project,
                  let room = try await store.roomSummaries(projectID: project.id).first?.room else {
                AppLog.record("hvac", "wall foot floor vent not seeded: no demo room")
                return
            }
            // Only into a test store (or one without files), never the app's own (second review of task 99, M5).
            let directory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
            guard HVACCandidateDebugStore.seedsMayWrite(arguments: arguments, directory: directory) else {
                AppLog.record("hvac", "wall foot floor vent not seeded: not a test store")
                return
            }
            var annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
            let supplies = annotations.hvac.indices.filter { annotations.hvac[$0].type == .supply }
            guard let index = supplies.last else {
                AppLog.record("hvac", "wall foot floor vent not seeded: no supply vent")
                return
            }
            var vent = annotations.hvac[index]
            let up = SIMD3<Float>(0, 1, 0)
            // Long side along the wall (world Z), short side across it, facing up out of the floor.
            vent.transform = try SpatialTransform.planeAligned(center: SIMD3(4 + behindWallMeters, 0, 1.0), normal: up, widthDirection: SIMD3(0, 0, 1))
            vent.widthMeters = 0.30
            vent.heightMeters = 0.10
            vent.surfaceNormal = CodableVector3(up)
            vent.direction = nil
            vent.detectionMethod = .visionAutomatic
            annotations.hvac[index] = vent
            try await store.saveAnnotations(annotations, projectID: project.id)
        } catch {
            AppLog.record("hvac", "wall foot floor vent not seeded: \(error.localizedDescription)")
        }
    }
}
#endif
