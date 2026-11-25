#if DEBUG
import Foundation
import IndoorAirMapperCore

/// Task b111, `-seedTiltedVent` (debug builds): the demo classroom's return vent as the scan would save a grille
/// that leans 30 degrees down from the east wall (its measured facing, its pose and its tilt), so the UI test of
/// Review in 3D shows a tilted plate without a scan.
@MainActor
enum TiltedVentSeeder {
    static let launchArgument = "-seedTiltedVent"
    static let tiltDegrees = 30

    static func seedIfRequested(arguments: [String], store: any ProjectStoring) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            guard let project = try await store.listProjects().first(where: { $0.project.name == DemoClassroom.projectName })?.project,
                  let room = try await store.roomSummaries(projectID: project.id).first?.room else {
                AppLog.record("hvac", "tilted vent not seeded: no demo room")
                return
            }
            // Second review of task 99 (M5): only into a test store (or one without files), never the app's own.
            let directory = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
            guard HVACCandidateDebugStore.seedsMayWrite(arguments: arguments, directory: directory) else {
                AppLog.record("hvac", "tilted vent not seeded: not a test store")
                return
            }
            var annotations = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
            guard let index = annotations.hvac.firstIndex(where: { $0.type == .returnAir }) else {
                AppLog.record("hvac", "tilted vent not seeded: no return vent")
                return
            }
            var vent = annotations.hvac[index]
            let angle = Float(tiltDegrees) * .pi / 180
            let normal = SIMD3<Float>(-cos(angle), -sin(angle), 0)
            let position = vent.transform.position
            vent.transform = try SpatialTransform.planeAligned(center: SIMD3(position.x - 0.03, position.y, position.z), normal: normal, widthDirection: SIMD3(0, 0, 1))
            vent.surfaceNormal = CodableVector3(normal)
            vent.detectionMethod = .visionAutomatic
            vent.plateTiltDegrees = tiltDegrees
            annotations.hvac[index] = vent
            try await store.saveAnnotations(annotations, projectID: project.id)
        } catch {
            AppLog.record("hvac", "tilted vent not seeded: \(error.localizedDescription)")
        }
    }
}
#endif
