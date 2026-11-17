import XCTest
@testable import IndoorAirMapperCore

/// Task 52: the points of a look. Task b104: the app makes no look any more, and the softmax over the
/// prompt vectors went with the model; these points count only for a look a file of build 87 or before
/// carries (HVACVentLookTests).
final class HVACPictureLookScoreTests: XCTestCase {
    // MARK: - Points by degree (task 57, measured at 50 on the owner's 77 crops and the synthetic set)

    func testPointsByDegreeForAndAgainst() {
        // One mapping with 0.55 as its zero: against below it, for above it, never both.
        XCTAssertEqual(HVACPictureLookScore.points(0.0), -25)
        XCTAssertEqual(HVACPictureLookScore.points(0.19), -25)
        XCTAssertEqual(HVACPictureLookScore.points(0.28), -19, "18.75 against")
        XCTAssertEqual(HVACPictureLookScore.points(0.55), 0)
        XCTAssertEqual(HVACPictureLookScore.points(0.65), 7, "6.58 for")
        XCTAssertEqual(HVACPictureLookScore.points(0.835), 19, "18.75, rounded as the scorer rounds")
        XCTAssertEqual(HVACPictureLookScore.points(0.93), 25)
        XCTAssertEqual(HVACPictureLookScore.points(1.0), 25)
    }

    func testTheThresholdsAreThoseOfTheMeasureAtFifty() {
        XCTAssertEqual(HVACPictureLookScoreConstants.lookForNoPoints, 0.55)
        XCTAssertEqual(HVACPictureLookScoreConstants.lookForAllPointsFor, 0.93)
        XCTAssertEqual(HVACPictureLookScoreConstants.lookForAllPointsAgainst, 0.19)
        XCTAssertEqual(HVACPictureLookScoreConstants.points, 25)
    }

    func testNoPointsWithoutALook() {
        XCTAssertEqual(HVACPictureLookScore.points(nil), 0)
        XCTAssertEqual(HVACPictureLookScore.points(.nan), 0)
    }
}
