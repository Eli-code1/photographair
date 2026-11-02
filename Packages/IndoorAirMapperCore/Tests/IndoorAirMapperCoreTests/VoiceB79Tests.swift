import XCTest
@testable import IndoorAirMapperCore

/// Build 79 voice pass (voice-audit-b79-report.md): the texts that no other test pinned.
final class VoiceB79Tests: XCTestCase {
    func testTheAirflowFailureNoteNamesReviewIn3D() {
        XCTAssertEqual(ReviewAirflowText.failureNote, "Estimated Air Movement couldn't be shown for this room; the rest of Review in 3D still works.")
        XCTAssertEqual(AppMessage.reviewAirflowNotShown.texts, [ReviewAirflowText.failureNote])
    }

    func testTheVentNotesNameTheVentsTabAndSayItPlainly() {
        XCTAssertEqual(ReviewAirflowText.noteText(.noPathwayOutsideRoom),
                       "No path could be drawn from this supply: it's outside the room model. Check its position in the Vents tab.")
        XCTAssertTrue(ReviewAirflowText.noteText(.noPathwayOutsideRoom).contains(AppWords.ventsTab), "one name for the tab")
        XCTAssertEqual(ReviewAirflowText.noteText(.movedOntoRoomSurface),
                       "This vent is just outside the room model, so the estimate puts it on the nearest wall or floor (its saved position isn't changed).")
    }

    func testNoAirflowTextSaysDoesNot() {
        for text in AppMessage.reviewVentNote.texts + AppMessage.reviewRoomAirMixed.texts + [ReviewAirflowText.failureNote, ReviewAirflowText.roomNotEstimatedLine, ReviewAirflowText.temperatureLegend, ReviewAirflowText.noLineLegend]
            where text != ReviewAirflowText.estimateNotice {
            XCTAssertFalse(text.contains("does not"), text)
            XCTAssertFalse(text.contains("could not"), text)
        }
    }

    func testTheThreeScanFirstLinesReadTheSame() {
        XCTAssertEqual(CO2SessionText.coachLine(.needsScan), CO2SessionText.airNeedsScan)
        XCTAssertEqual(CO2SessionText.whyNotLine(.noRoomSize, minutes: []), CO2SessionText.airNeedsScan)
    }

    func testTheCurrentLineStartsWithTheSensorsName() {
        XCTAssertEqual(CO2SensorText.currentLine(ageSeconds: 5, sensorID: "Aranet4 12345"), "Aranet4 12345, just now")
    }

    /// The owner's one name for the screen, also in the edit sheet's footer.
    func testTheEditSheetFooterNamesReviewIn3D() {
        XCTAssertEqual(TypedPositionRepair.movesOnTheModel, "To change where it is, tap Move in Review in 3D.")
    }

    /// "Never seen" sat under a header that said the app had seen them; the header now fits every row.
    func testTheMissedVentsHeaderFitsTheNeverSeenRow() {
        XCTAssertEqual(HVACAnswerText.missedSection, "Vents you added by hand")
        XCTAssertFalse(HVACAnswerText.missedSection.contains("had seen"))
    }
}
