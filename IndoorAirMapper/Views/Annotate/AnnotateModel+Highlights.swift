import Foundation
import IndoorAirMapperCore
import simd

/// The owner's idea (task 37): candidates the app found are drawn as light outlines in the camera
/// picture, and a tap marks one as a vent and opens the confirm sheet with its size.
extension AnnotateModel {
    /// Shown only while nothing else is going on and the frame is verified (markers in the wrong
    /// place look right and are not; the same holds for outlines).
    var showsHighlights: Bool {
        environment.featureFlags.automaticHVACDetection && mode == .idle && sheet == nil && framePresentation.showsMarkers
    }

    /// The candidates that may be highlighted. MERGE (task 36): filter with task 36's rules
    /// (the candidates it shows in its first list).
    var highlightableCandidates: [HVACCandidate] {
        environment.hvacPipeline.candidates(for: roomID) ?? []
    }

    var highlights: [VentHighlight] {
        guard showsHighlights, let camera = viewCamera else { return [] }
        return VentHighlightPlanner.highlights(candidates: highlightableCandidates, camera: camera, marked: markedCandidateIDs)
    }

    /// A tap on an outline: in the annotation screen it marks the candidate and opens the confirm
    /// sheet, where the type is asked. Taken back with a second tap before the sheet is saved.
    func tapHighlight(_ id: UUID) async {
        markedCandidateIDs = VentHighlightPlanner.toggled(markedCandidateIDs, id)
        guard markedCandidateIDs.contains(id) else { return }
        let review = candidateReview ?? HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment, editor: editor, confirmGate: candidateConfirmGate)
        candidateReview = review
        await review.load()
        guard let row = (review.list.likely + review.list.lessLikely).first(where: { $0.id == id }) else {
            markedCandidateIDs = markedCandidateIDs.filter { $0 != id }
            return
        }
        markedRow = row
        sheet = .markedCandidate
        await review.loadSuggestion(for: row)
    }

    /// The confirm sheet of a marked candidate was saved: the vent is stored through the review
    /// model (one editor for the room), with the frame check right before the write.
    func confirmMarked(type: HVACType, direction: VentDirectionStoredValues, shown: VentTypeSuggestion?) async -> Bool {
        guard let review = candidateReview, let row = markedRow else { return false }
        let saved = await review.confirm(row, type: type, direction: direction, shownSuggestion: shown)
        if saved {
            markedCandidateIDs = markedCandidateIDs.filter { $0 != row.id }
            markedRow = nil
            await refreshFromEditor()
            showSaved(.hvac(type))
        }
        return saved
    }

    /// Closing the sheet without saving keeps nothing: an outline that was marked and not
    /// confirmed is neither a vent nor a rejection.
    func dismissMarked() {
        if let row = markedRow { markedCandidateIDs = markedCandidateIDs.filter { $0 != row.id } }
        markedRow = nil
    }
}
