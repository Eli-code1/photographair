import XCTest
@testable import IndoorAirMapperCore

/// Blind round 3, before Finish: what the flight recorder says about RoomPlan's start, for the steps no test can see
/// (RoomPlan runs only on an iPad with LiDAR). A call made is not a call that worked, so each fact is read back.
final class RoomPlanStartCheckTests: XCTestCase {
    private func facts(_ change: (inout RoomPlanStartCheck.Facts) -> Void = { _ in }) -> RoomPlanStartCheck.Facts {
        var f = RoomPlanStartCheck.Facts(sessionExistedWhenMade: true, receiverWasSet: true, sameSessionAsWhenMade: true,
                                         usesTheAppsCameraSession: true, viewIsInWindow: true, viewWidth: 1024, viewHeight: 1366,
                                         appIsActive: true)
        change(&f)
        return f
    }

    func testAllAsAssumedSaysSo() {
        XCTAssertEqual(RoomPlanStartCheck.surprises(facts()), [])
        XCTAssertEqual(RoomPlanStartCheck.line(facts()), "RoomPlan run requested, all as assumed, view 1024x1366")
    }

    func testEachSurpriseIsNamed() {
        let f = facts {
            $0.sessionExistedWhenMade = false
            $0.receiverWasSet = false
            $0.sameSessionAsWhenMade = false
            $0.usesTheAppsCameraSession = false
            $0.viewIsInWindow = false
            $0.viewWidth = 0
            $0.appIsActive = false
        }
        XCTAssertEqual(RoomPlanStartCheck.surprises(f), [
            "no capture session when the view was made",
            "the receiver wasn't set on the session",
            "the capture session changed after the view was made",
            "RoomPlan runs its own camera session, not the app's",
            "the view isn't in a window",
            "the view has no size",
            "the app isn't active",
        ])
        XCTAssertTrue(RoomPlanStartCheck.line(f).hasPrefix("RoomPlan run requested, surprises: no capture session when the view was made; "))
    }

    func testTheFirstFrameIsReportedOnce() {
        var watch = RoomPlanFirstFrameWatch(startedAt: 100)
        XCTAssertNil(watch.observe(hasFreshFrame: false, at: 100.5))
        XCTAssertEqual(watch.observe(hasFreshFrame: true, at: 101.25), "first camera frame 1.2 s after RoomPlan started")
        XCTAssertNil(watch.observe(hasFreshFrame: true, at: 102))
        XCTAssertNil(watch.observe(hasFreshFrame: false, at: 120))
    }

    func testNoFrameIsReportedOnceAfterTheLimitAndAgainWhenOneComes() {
        var watch = RoomPlanFirstFrameWatch(startedAt: 0)
        XCTAssertNil(watch.observe(hasFreshFrame: false, at: 4.9))
        XCTAssertEqual(watch.observe(hasFreshFrame: false, at: 5), "no camera frame 5.0 s after RoomPlan started")
        XCTAssertNil(watch.observe(hasFreshFrame: false, at: 9))
        XCTAssertEqual(watch.observe(hasFreshFrame: true, at: 12), "first camera frame 12.0 s after RoomPlan started")
    }
}
