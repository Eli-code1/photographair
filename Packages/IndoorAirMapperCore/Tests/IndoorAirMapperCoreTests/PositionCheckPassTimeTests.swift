import XCTest
@testable import IndoorAirMapperCore

/// Second review of task 108, m-new-5: the recorder's "origin put back N s after the pass" belongs to the pass in
/// force only. Once the position is no longer confirmed, the pass is forgotten; putting the origin back keeps it.
final class PositionCheckPassTimeTests: XCTestCase {
    func testThePassIsForgottenOnceThePositionIsNoLongerConfirmed() {
        XCTAssertTrue(WorldFrameState.unverified.forgetsThePassedCheck)
        XCTAssertTrue(WorldFrameState.lost.forgetsThePassedCheck)
        XCTAssertTrue(WorldFrameState.notEstablished.forgetsThePassedCheck)
        XCTAssertFalse(WorldFrameState.restoring.forgetsThePassedCheck, "the marker putting the origin back is what the line reports")
        XCTAssertFalse(WorldFrameState.held.forgetsThePassedCheck)
    }
}
