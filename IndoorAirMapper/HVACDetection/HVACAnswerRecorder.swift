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

    /// Task 58: "Bring Back" of a candidate dismissed during the scan takes its rejection out of the file.
    func removeRejectionDuringScan(of candidateID: UUID) async {
        show(await HVACAnswerRecording.removeRejectionDuringScan(of: candidateID, projectStore: store), outcome: .rejectionTakenBack)
    }

    /// For a vent the user placed by hand, in AR (by the transform it saved) or in the 3D review
    /// (by its id). What is decided and built is in the package (`HVACAnswerRecording`).
    func recordAddedByHand(_ vent: HVACAnswerRecording.VentReference, projectID: UUID, roomID: UUID) async {
        let known = await pipeline.allKnownCandidates(projectID: projectID, roomID: roomID)
        let pipeline = pipeline
        show(await HVACAnswerRecording.recordAddedByHand(
            vent, knownCandidates: known, store: store, projectID: projectID, roomID: roomID, date: Date(),
            keepingPicture: { await pipeline.keepAnsweredPicture(of: $0) }
        ), outcome: .addedByHand)
    }

    /// Task 36: the candidate the app saw where a vent is being placed by hand, shown or not,
    /// with its picture when one was kept. The finding itself is `HVACSeenCandidateFinder`.
    func seenCandidate(near position: SIMD3<Float>, projectID: UUID, roomID: UUID) async -> HVACSeenCandidate? {
        let known = await pipeline.allKnownCandidates(projectID: projectID, roomID: roomID)
        guard let found = HVACSeenCandidateFinder.candidate(near: position, among: known) else { return nil }
        let source = await pipeline.thumbnailSources(projectID: projectID, roomID: roomID)[found.id]
        let candidate = HVACCandidate.addingThumbnailFacts(to: [found], from: source.map { [$0.info] } ?? []).first ?? found
        let picture = source.flatMap { HVACCandidatePicture(candidateID: candidate.id, number: 0, data: $0.data, info: $0.info) }
        return HVACSeenCandidate(candidate: candidate, picture: picture)
    }

    /// Task 36: the user took the picture and size of the candidate the app saw there.
    func recordUsedSeenCandidate(_ candidate: HVACCandidate, type: HVACType, projectID: UUID, roomID: UUID) async {
        let pipeline = pipeline
        show(await HVACAnswerRecording.recordUsedSeenCandidate(
            candidate, type: type, store: store, projectID: projectID, roomID: roomID, date: Date(),
            keepingPicture: { await pipeline.keepAnsweredPicture(of: $0) }
        ), outcome: .confirmed)
    }

    private func show(_ result: HVACAnswerRecording.Outcome, outcome: HVACAnswerOutcome) {
        switch result {
        case .recorded: diagnostics.recordAnswer(succeeded: true, outcome: outcome)
        case .failed, .ventNotFound: diagnostics.recordAnswer(succeeded: false, outcome: outcome)
        case .noAnswerStore: break
        }
    }
}
