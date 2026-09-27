#if DEBUG
import Foundation
import IndoorAirMapperCore

/// `-seedHVACCandidates` (debug builds only): gives the demo room the three candidates of the
/// package fixture, so the review screen can be tested in the simulator, where nothing is detected.
@MainActor
enum HVACCandidateSeeder {
    static let launchArgument = "-seedHVACCandidates"
    /// Also seeds a scan-alignment.json that says "suspect" without the user's override, so the
    /// review screen's warning and disabled Confirm can be tested. Without it the seed says "aligned".
    static let suspectAlignmentArgument = "-seedSuspectAlignment"

    /// The in-memory store used by UI tests cannot hand a file back (it has no file URLs), so the
    /// seeded alignment document is also kept here for the review screen. Debug builds only.
    private(set) static var alignmentDocuments: [UUID: ScanAlignmentDocument] = [:]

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
            let isSuspect = arguments.contains(suspectAlignmentArgument)
            let alignment = ScanAlignmentDocument(
                roomID: room.id,
                checkedAt: Date(),
                result: ScanAlignmentResult(sampleCount: 20, agreeingCount: isSuspect ? 2 : 18, ignoredSampleCount: 0, medianDistanceMeters: isSuspect ? 0.9 : 0.02, verdict: isSuspect ? .suspect : .aligned)
            )
            try await store.saveArtifact(JSONCoding.encoder().encode(alignment), kind: .scanAlignment, projectID: project.id, roomID: room.id)
            alignmentDocuments[room.id] = alignment
            // For the same reason the pipeline also carries the candidates for this session.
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
