import XCTest
@testable import IndoorAirMapperCore

final class ReviewAirflowPolicyTests: XCTestCase {
    func testDisclaimerIsSpecSection59Verbatim() {
        XCTAssertEqual(ReviewAirflowText.disclaimerTitle, "ESTIMATED AIR MOVEMENT")
        XCTAssertEqual(
            ReviewAirflowText.disclaimerMessage,
            "This visualization is a qualitative estimate based on room geometry and annotated HVAC locations.\n\nIt is not a measurement of airflow speed or ventilation rate."
        )
        XCTAssertEqual(ReviewAirflowText.continueButton, "Continue")
    }

    func testHeadingAndLegendAreFixed() {
        XCTAssertEqual(ReviewAirflowText.heading, "Estimated Air Movement")
        XCTAssertEqual(ReviewAirflowText.legend, "Qualitative estimate. Not a measurement of airflow speed or ventilation rate.")
    }

    func testFixedTextContainsNoAirflowQuantity() {
        let all = [ReviewAirflowText.disclaimerTitle, ReviewAirflowText.disclaimerMessage, ReviewAirflowText.heading, ReviewAirflowText.legend, ReviewAirflowText.failureNote, ReviewAirflowText.noVentsNote].joined(separator: " ")
        XCTAssertNil(all.range(of: #"\d\s*(m/s|CFM|ACH)"#, options: .regularExpression))
    }

    func testAirflowIsUnavailableWhenTheFeatureFlagIsOff() {
        var flags = FeatureFlags.defaults
        flags.qualitativeAirflow = false
        XCTAssertFalse(ReviewAirflowPolicy.isAvailable(flags: flags))
        XCTAssertTrue(ReviewAirflowPolicy.isAvailable(flags: .defaults))
    }

    func testDisclaimerIsNeededOnlyUntilAcknowledged() {
        XCTAssertTrue(ReviewAirflowPolicy.needsDisclaimer(AirflowSettings()))
        XCTAssertFalse(ReviewAirflowPolicy.needsDisclaimer(AirflowSettings(disclaimerAcknowledged: true)))
    }

    func testStreamlinesNeedBothTheFlagAndTheRoomSetting() {
        var flags = FeatureFlags.defaults
        XCTAssertTrue(ReviewAirflowPolicy.includesStreamlines(flags: flags, settings: AirflowSettings(showStreamlines: true)))
        XCTAssertFalse(ReviewAirflowPolicy.includesStreamlines(flags: flags, settings: AirflowSettings(showStreamlines: false)))
        flags.airflowStreamlines = false
        XCTAssertFalse(ReviewAirflowPolicy.includesStreamlines(flags: flags, settings: AirflowSettings(showStreamlines: true)))
    }

    func testAcknowledgingEnablesAndRemembersTheDisclaimer() {
        let settings = ReviewAirflowPolicy.acknowledgedAndEnabled(AirflowSettings(showStreamlines: false, gridResolutionMeters: 0.4))
        XCTAssertTrue(settings.isEnabled)
        XCTAssertTrue(settings.disclaimerAcknowledged)
        XCTAssertFalse(settings.showStreamlines, "Other settings are kept.")
        XCTAssertEqual(settings.gridResolutionMeters, 0.4)
    }

    func testDetailControlReadsLessNormalMore() {
        XCTAssertEqual(ReviewAirflowText.detailLabel, "Detail")
        XCTAssertEqual(AirflowDetail.allCases.map(ReviewAirflowText.detailTitle), ["Less", "Normal", "More"])
    }
}
