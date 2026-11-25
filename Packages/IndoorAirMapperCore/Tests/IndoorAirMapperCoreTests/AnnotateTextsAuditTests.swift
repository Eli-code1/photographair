import XCTest
@testable import IndoorAirMapperCore

/// Audit ANNO-12: small text points of the camera screen and the vent lists.
final class AnnotateTextsAuditTests: XCTestCase {
    /// The owner's name for these is the list's, Possible Vents (task b107): "found" read as certain.
    func testVoiceOverReadsAnOutlineAsOneOfThePossibleVents() {
        XCTAssertEqual(VentHighlightPlanner.possibleLabel, "One of the Possible Vents")
    }

    /// One answer, one name: the confirm sheet's button says what the lists say.
    func testTheConfirmSheetNamesNotAVentAsTheListsDo() {
        XCTAssertEqual(VentSuggestionText.rejectCandidate, HVACCandidateText.notAVentButton)
    }

    /// A failed save names a vent the way every screen does, never "the HVAC feature".
    func testAVentThatIsGoneIsCalledAVent() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        do {
            try await editor.relocateHVAC(
                id: UUID(), to: try AnnotationEditorTestSupport.transform(x: 1), surfaceNormal: nil, trackingQuality: .normal,
                now: AnnotationEditorTestSupport.date
            )
            XCTFail("a vent that isn't there can't be moved")
        } catch {
            let text = AnnotateSaveFailure.message(for: error)
            XCTAssertTrue(text.contains("vent"), text)
            XCTAssertFalse(text.contains("HVAC"), text)
        }
    }

    /// The camera screen's photo messages and aim hints are written in the package, so the word tests read them.
    func testThePhotoMessagesAndAimHintsAreInTheCameraScreensWords() {
        let words = AppMessage.annotationWords.texts
        let texts = [AnnotateMarkingTexts.noPhotoCameraOff, AnnotateMarkingTexts.photoNotMade, AnnotateMarkingTexts.aimAtFirstPoint,
                     AnnotateMarkingTexts.aimAtNewPosition, AnnotateMarkingTexts.nothingSavedLine]
            + HVACType.allCases.map(AnnotateMarkingTexts.aimAtVentCenter)
        for text in texts {
            XCTAssertTrue(words.contains(text), text)
        }
        // "Encoded" is a word of the machinery.
        XCTAssertFalse(AnnotateMarkingTexts.photoNotMade.lowercased().contains("encod"))
        XCTAssertTrue(AnnotateMarkingTexts.photoNotMade.contains("n't"), "a contraction where a person would say one")
    }
}
