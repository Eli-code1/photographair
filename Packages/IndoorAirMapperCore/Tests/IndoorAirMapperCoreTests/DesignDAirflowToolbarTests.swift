import XCTest
@testable import IndoorAirMapperCore

/// Design batch D, points 2 and 3 (review D, ranks 9 and 10): airflow with one switch and one line,
/// and the camera toolbar with the three tasks of the room in reach.
final class DesignDAirflowToolbarTests: XCTestCase {
    // MARK: Airflow (J4, J31 to J33, L5)

    func testSwitchingAirflowOnShowsItAtOnceAndRemembersIt() {
        let settings = ReviewAirflowPolicy.switchedOn(AirflowSettings(showStreamlines: false, gridResolutionMeters: 0.4))
        XCTAssertTrue(settings.isEnabled)
        XCTAssertTrue(settings.disclaimerAcknowledged, "the file still says the estimate was shown")
        XCTAssertEqual(settings.gridResolutionMeters, 0.4, "other settings are kept")
    }

    func testTheLinesAreAlwaysDrawnLessDrawsFewer() {
        XCTAssertTrue(ReviewAirflowPolicy.includesStreamlines(AirflowSettings(showStreamlines: false)), "an older file that hid them shows them again")
        XCTAssertTrue(ReviewAirflowPolicy.includesStreamlines(AirflowSettings(showStreamlines: true)))
    }

    func testThePanelHasOneSwitchAndTheAmountInThreeWords() {
        XCTAssertEqual(ReviewAirflowText.showSwitch, "Show airflow")
        XCTAssertEqual(AirflowDetail.allCases.map(ReviewAirflowText.detailTitle), ["Less", "Normal", "More"])
    }

    func testTheLegendIsOneLine() {
        XCTAssertEqual(ReviewAirflowText.legend, "Likely air movement. An estimate.")
        XCTAssertFalse(ReviewAirflowText.legend.contains("\n"))
        XCTAssertTrue(AppMessage.reviewWords.texts.contains(ReviewAirflowText.legend))
        XCTAssertTrue(AppMessage.reviewWords.texts.contains(ReviewAirflowText.showSwitch))
    }

    // MARK: The camera toolbar (G3, G5 to G7, H10)

    func testTheToolbarHoldsTheThreeTasksOfTheRoomAndVentsFound() {
        XCTAssertEqual(AnnotateToolbarPolicy.mainTools, [.sampler, .hvac, .photo, .hvacCandidates])
        XCTAssertEqual(AnnotateToolbarPolicy.moreTools, [.measure])
    }

    func testTheReferencePointToolIsGone() {
        XCTAssertFalse(AnnotateTool.allCases.map(\.rawValue).contains("referencePoint"))
    }

    func testTheVentsFoundToolSaysHowManyWhenKnown() {
        XCTAssertEqual(AnnotateToolbarPolicy.ventsFoundTitle(count: 3), "Vents Found (3)")
        XCTAssertEqual(AnnotateToolbarPolicy.ventsFoundTitle(count: nil), "Vents Found")
        XCTAssertEqual(AnnotateToolbarPolicy.ventsFoundTitle(count: 0), "Vents Found")
    }
}
