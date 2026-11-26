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

    func testThePassTimeTheSessionKeepsIsClearedOnceThePositionIsNoLongerConfirmed() {
        // Third round m-6: the bookkeeping `ARSessionManager` forwards every world frame state change to.
        var pass = PositionCheckPassTime()
        XCTAssertNil(pass.secondsSinceThePass(at: 5))
        pass.passed(at: 10)
        pass.frameStateChanged(to: .restoring)
        pass.frameStateChanged(to: .held)
        XCTAssertEqual(pass.secondsSinceThePass(at: 12.5) ?? 0, 2.5, accuracy: 1e-9, "the marker putting the origin back keeps it")
        pass.frameStateChanged(to: .unverified)
        XCTAssertNil(pass.secondsSinceThePass(at: 13), "an old pass is not named after the position was lost")
        pass.frameStateChanged(to: .held)
        XCTAssertNil(pass.secondsSinceThePass(at: 14), "only a new pass sets it again")
        pass.passed(at: 20)
        pass.frameStateChanged(to: .lost)
        XCTAssertNil(pass.secondsSinceThePass(at: 21))
        pass.passed(at: 30)
        pass.frameStateChanged(to: .notEstablished)
        XCTAssertNil(pass.secondsSinceThePass(at: 31))
    }
}
