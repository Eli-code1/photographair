import XCTest
@testable import IndoorAirMapperCore

/// Audit SCAN-5: the scan-finished screen said "placing with the camera is over for this room" and dropped Check
/// Position when the iPad was only finding its place again: it read a snapshot of "Try Again is offered", which is false
/// while the frame is restoring. Only a check that gave up ends placing; anything else offers Check Position.
final class ScanCompletionPositionTests: XCTestCase {
    func testAFrameThatIsOnlyFindingItsPlaceStillOffersCheckPosition() {
        let restoring = ScanRules.completionPosition(frameHeld: false, hasGivenUp: false)
        XCTAssertTrue(restoring.offersCheckPosition)
        XCTAssertFalse(restoring.placingIsOver)
    }

    func testOnlyACheckThatGaveUpEndsPlacing() {
        let givenUp = ScanRules.completionPosition(frameHeld: false, hasGivenUp: true)
        XCTAssertFalse(givenUp.offersCheckPosition)
        XCTAssertTrue(givenUp.placingIsOver)
    }

    func testAHeldFrameNeedsNoCheck() {
        let held = ScanRules.completionPosition(frameHeld: true, hasGivenUp: false)
        XCTAssertTrue(held.offersCheckPosition, "as before: the screen offers what it would with the frame held")
        XCTAssertFalse(held.placingIsOver)
    }
}
