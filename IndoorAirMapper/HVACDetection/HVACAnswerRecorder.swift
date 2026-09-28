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
        await HVACAnswerRecording.model(store: store)
    }

    func record(_ entry: HVACAnswerEntry) async {
        show(await HVACAnswerRecording.record(entry, projectStore: store), outcome: entry.outcome)
    }

    /// For a vent the user placed by hand, in AR (by the transform it saved) or in the 3D review
    /// (by its id). What is decided and built is in the package (`HVACAnswerRecording`).
    func recordAddedByHand(_ vent: HVACAnswerRecording.VentReference, projectID: UUID, roomID: UUID) async {
        let known = await pipeline.allKnownCandidates(projectID: projectID, roomID: roomID)
        show(await HVACAnswerRecording.recordAddedByHand(vent, knownCandidates: known, store: store, projectID: projectID, roomID: roomID, date: Date()), outcome: .addedByHand)
    }

    private func show(_ result: HVACAnswerRecording.Outcome, outcome: HVACAnswerOutcome) {
        switch result {
        case .recorded: diagnostics.recordAnswer(succeeded: true, outcome: outcome)
        case .failed, .ventNotFound: diagnostics.recordAnswer(succeeded: false, outcome: outcome)
        case .noAnswerStore: break
        }
    }
}
