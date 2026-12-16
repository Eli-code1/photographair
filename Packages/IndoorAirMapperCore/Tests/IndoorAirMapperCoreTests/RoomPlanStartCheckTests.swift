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

    // Field, build 107 on iPadOS 27.2.1: the camera session showed no configuration, or only the app's own plain one,
    // so RoomPlan's run never reached it. The capture session is handed the app's camera session whenever it differs.

    func testTheAppsCameraSessionIsHandedOverOnlyWhenRoomPlanHasAnother() {
        XCTAssertTrue(RoomPlanStartCheck.mustHandOverTheAppsCameraSession(facts { $0.usesTheAppsCameraSession = false }))
        XCTAssertFalse(RoomPlanStartCheck.mustHandOverTheAppsCameraSession(facts()))
    }

    func testTheHandOverIsWrittenDown() {
        XCTAssertEqual(RoomPlanStartCheck.handOverLine(usesTheAppsCameraSessionAfterwards: true),
                       "RoomPlan was given the app's camera session before its run")
        XCTAssertEqual(RoomPlanStartCheck.handOverLine(usesTheAppsCameraSessionAfterwards: false),
                       "RoomPlan was given the app's camera session before its run, but kept its own")
    }

    // Whether RoomPlan ever ran the camera session, from the configuration it has: RoomPlan runs its own subclass of
    // ARWorldTrackingConfiguration (measured on iPadOS 26.5), the app runs the plain class.

    func testTheConfigurationSaysWhoRanTheCameraSession() {
        XCTAssertEqual(RoomPlanStartCheck.whoRan(configurationType: nil), .nobody)
        XCTAssertEqual(RoomPlanStartCheck.whoRan(configurationType: "ARWorldTrackingConfiguration"), .theAppOnly)
        XCTAssertEqual(RoomPlanStartCheck.whoRan(configurationType: "RSWorldTrackingConfiguration"), .roomPlan)
    }

    func testTheTimeoutLineSaysWhoRanTheCameraSession() {
        XCTAssertEqual(RoomPlanStartCheck.timeoutLine(whoRan: .nobody), "RoomPlan never ran the camera session (no configuration)")
        XCTAssertEqual(RoomPlanStartCheck.timeoutLine(whoRan: .theAppOnly), "RoomPlan never ran the camera session (only the app's own configuration)")
        XCTAssertEqual(RoomPlanStartCheck.timeoutLine(whoRan: .roomPlan), "RoomPlan ran the camera session but never said it started")
    }
}
