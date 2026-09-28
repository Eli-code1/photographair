import Foundation
import IndoorAirMapperCore

/// Keeps the user's answers about vents for learning (Task 33): confirmed and rejected candidates
/// and vents added by hand. A failed write never fails the user's save: it is logged without any
/// user text and shown in the diagnostics.
@MainActor
struct HVACAnswerRecorder {
    let store: any ProjectStoring
    let diagnostics: DiagnosticsModel
    let pipeline: HVACDetectionPipeline

    init(environment: AppEnvironment) {
        store = environment.projectStore
        diagnostics = environment.diagnostics
        pipeline = environment.hvacPipeline
    }

    /// What was learned so far, nil when the store keeps no answers or they cannot be read.
    /// Without it the scores are the fixed table's, as before.
    func loadModel() async -> HVACAnswerModel? {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else { return nil }
        do {
            return HVACAnswerModel(log: try await logStore.loadHVACAnswerLog())
        } catch {
            AppLog.hvac.error("hvac-answers.json could not be read, scores use the fixed table: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    func record(_ entry: HVACAnswerEntry) async {
        guard let logStore = HVACAnswerLogStorage.logStore(for: store) else { return }
        do {
            try await logStore.appendHVACAnswer(entry)
            diagnostics.recordAnswer(succeeded: true, outcome: entry.outcome)
        } catch {
            AppLog.hvac.error("An answer about a vent could not be kept: \(String(describing: error), privacy: .public)")
            diagnostics.recordAnswer(succeeded: false, outcome: entry.outcome)
        }
    }

    /// For a vent the user placed by hand, in AR or in the 3D review. Every candidate the app
    /// knows for the room is compared: those of this session of any status, and the saved ones.
    func recordAddedByHand(_ vent: HVACAnnotation, projectID: UUID, roomID: UUID) async {
        let annotations = (try? await store.loadAnnotations(projectID: projectID, roomID: roomID)) ?? RoomAnnotations(roomID: roomID)
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        let room = try? await store.loadRoom(projectID: projectID, roomID: roomID)
        let candidates = await pipeline.allKnownCandidates(projectID: projectID, roomID: roomID)
        let model = await loadModel()
        let entry = HVACAnswerEntryBuilder.addedByHand(
            vent,
            candidates: candidates,
            annotations: annotations,
            context: geometry?.spatialContext ?? RoomSpatialContext(),
            roomScanCompletedAt: room?.scanCompletedAt,
            scorer: HVACCandidateScorer(answers: model),
            projectID: projectID,
            roomID: roomID,
            date: Date()
        )
        await record(entry)
    }
}
