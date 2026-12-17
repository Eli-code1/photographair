import XCTest
@testable import IndoorAirMapperCore

final class ReviewAirflowPolicyTests: XCTestCase {
    func testHeadingAndLegendAreFixed() {
        XCTAssertEqual(ReviewAirflowText.heading, "Estimated Air Movement")
        XCTAssertEqual(ReviewAirflowText.legend, "Airflow sketch if the vents are running.")
    }

    func testFixedTextContainsNoAirflowQuantity() {
        let all = [ReviewAirflowText.showSwitch, ReviewAirflowText.heading, ReviewAirflowText.legend, ReviewAirflowText.failureNote, ReviewAirflowText.noVentsNote].joined(separator: " ")
        XCTAssertNil(all.range(of: #"\d\s*(m/s|CFM|ACH)"#, options: .regularExpression))
    }

    func testAirflowIsUnavailableWhenTheFeatureFlagIsOff() {
        var flags = FeatureFlags.defaults
        flags.qualitativeAirflow = false
        XCTAssertFalse(ReviewAirflowPolicy.isAvailable(flags: flags))
        XCTAssertTrue(ReviewAirflowPolicy.isAvailable(flags: .defaults))
    }

    func testSwitchingOnEnablesAndKeepsTheOtherSettings() {
        let settings = ReviewAirflowPolicy.switchedOn(AirflowSettings(showStreamlines: false, gridResolutionMeters: 0.4))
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
