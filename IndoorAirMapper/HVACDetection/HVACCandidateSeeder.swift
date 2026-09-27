#if DEBUG
import Foundation
import IndoorAirMapperCore

/// `-seedHVACCandidates` (debug builds only): gives the demo room the three candidates of the
/// package fixture, so the review screen can be tested in the simulator, where nothing is detected.
@MainActor
enum HVACCandidateSeeder {
    static let launchArgument = "-seedHVACCandidates"

    static func seedIfRequested(arguments: [String], environment: AppEnvironment) async {
        guard arguments.contains(launchArgument) else { return }
        do {
            let store = environment.projectStore
            guard let project = try await store.listProjects().first(where: { $0.project.name == DemoClassroom.projectName })?.project,
                  let room = try await store.roomSummaries(projectID: project.id).first?.room else {
                AppLog.hvac.error("No demo room to seed HVAC candidates into")
                return
            }
            let document = HVACCandidatesDocument.demo(roomID: room.id)
            try await store.saveArtifact(JSONCoding.encoder().encode(document), kind: .hvacCandidates, projectID: project.id, roomID: room.id)
            // The in-memory store used by UI tests cannot hand the file back (it has no file URLs),
            // so the pipeline also carries the candidates for this session.
            environment.hvacPipeline.memory[room.id] = HVACDetectionPipeline.RoomMemory(
                tracker: HVACCandidateTracker(),
                carried: document.candidates
            )
        } catch {
            AppLog.hvac.error("Demo HVAC candidates could not be seeded: \(String(describing: error), privacy: .public)")
        }
    }
}
#endif
