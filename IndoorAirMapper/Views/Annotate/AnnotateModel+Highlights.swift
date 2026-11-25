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

    /// Review A, I1: the camera of the view is kept only while something follows it: the outline
    /// under review, the outline search (it reads where the camera is), and highlights that have
    /// a candidate to draw. A hand-held iPad moves every frame, and each new camera redraws what
    /// reads it.
    var needsViewCamera: Bool {
        mode == .reviewingOutline || mode == .findingOutline || (showsHighlights && !highlightableCandidates.isEmpty)
    }

    /// The candidates that may be highlighted: those task 36 offers, never one it set aside.
    var highlightableCandidates: [HVACCandidate] {
        environment.hvacPipeline.shownCandidates(for: roomID)
    }

    var highlights: [VentHighlight] {
        // Task 95's review, Low 2: the candidates are in the scan's numbers, so the camera that draws them is too (task
        // 95's `viewCameraInTheScan`, the one the outline under review uses).
        guard showsHighlights, let camera = viewCameraInTheScan else { return [] }
        // Task 66: an outline tapped during the scan is drawn as marked here too.
        let marked = markedCandidateIDs + scanMarkIDs
        // Audit PIPE-7: the scan's rule of build 96 for every outline; review of task 96, L4: what was brought back too.
        let broughtBack = environment.hvacPipeline.broughtBackOnDisk[roomID] ?? []
        let outlinable = VentHighlightPlanner.outlinable(highlightableCandidates, marked: marked, broughtBack: broughtBack)
        return VentHighlightPlanner.highlights(candidates: outlinable, camera: camera, marked: marked)
    }

    /// Task 66: the marks stored during the scan whose vents are not saved yet.
    func refreshScanMarks() async {
        scanMarkIDs = await HVACScanMarkStore.marks(store: environment.projectStore, projectID: projectID, roomID: roomID).map(\.candidateID)
    }

    /// Task 66: once per visit, when the vents can be placed and nothing else is open, the list
    /// opens with "Marked during the scan" on top.
    func openMarkedGroupIfNeeded() {
        guard !didOpenMarkedGroup, !scanMarkIDs.isEmpty, sheet == nil, mode == .idle,
              environment.featureFlags.automaticHVACDetection else { return }
        didOpenMarkedGroup = true
        AppLog.record("hvac", "marked group opened marks=\(scanMarkIDs.count)")
        sheet = .hvacCandidates
    }

    /// A tap on an outline: in the annotation screen it marks the candidate and opens the confirm
    /// sheet, where the type is asked. Taken back with a second tap before the sheet is saved.
    func tapHighlight(_ id: UUID) async {
        // Task 66: marked during the scan already: its one step is in the list's group.
        if scanMarkIDs.contains(id) {
            sheet = .hvacCandidates
            return
        }
        markedCandidateIDs = VentHighlightPlanner.toggled(markedCandidateIDs, id)
        guard markedCandidateIDs.contains(id) else { return }
        let review = candidateReview ?? HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment, editor: editor, confirmGate: candidateConfirmGate)
        candidateReview = review
        await review.load()
        // Audit ANNO-7: a second tap during the wait took the mark back, or something else opened meanwhile. Review of
        // task 95, Low 5: then the mark is taken back too, so the outline isn't drawn as marked with no sheet.
        guard markedCandidateIDs.contains(id) else { return }
        guard mode == .idle, sheet == nil else {
            markedCandidateIDs = markedCandidateIDs.filter { $0 != id }
            return
        }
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
    func confirmMarked(type: HVACType, airAnswer: VentAirAnswer?, direction: VentDirectionStoredValues, shown: VentTypeSuggestion?) async -> Bool {
        guard let review = candidateReview, let row = markedRow else { return false }
        let saved = await review.confirm(row, type: type, airAnswer: airAnswer, direction: direction, shownSuggestion: shown)
        if saved {
            // `markedRow` stays until the sheet has closed (`sheetDismissed`): the sheet reads it
            // while it slides out (review A, M2).
            markedCandidateIDs = markedCandidateIDs.filter { $0 != row.id }
            await refreshFromEditor()
            showSaved(.hvac(type))
        }
        return saved
    }

    /// Closing the sheet without saving keeps nothing: an outline that was marked and not
    /// confirmed is neither a vent nor a rejection. Called once the sheet has closed.
    func dismissMarked() {
        if let row = markedRow { markedCandidateIDs = markedCandidateIDs.filter { $0 != row.id } }
        markedRow = nil
    }
}
