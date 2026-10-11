import XCTest
@testable import IndoorAirMapperCore

/// Point 7 of task 54: the main thread is watched, so the next stall of the camera says what the
/// app was doing. A ping held more than 500 ms is a hitch, one line per hitch, not per ping.
final class MainThreadHitchWatchTests: XCTestCase {
    func testAPingServedInTimeIsNoHitch() {
        var watch = MainThreadHitchWatch()
        XCTAssertTrue(watch.shouldPing(at: 10))
        XCTAssertNil(watch.pingServed(at: 10.3))
        XCTAssertNil(watch.pingServed(at: 10.5), "a ping is served once")
    }

    func testAPingHeldOverHalfASecondIsAHitch() throws {
        var watch = MainThreadHitchWatch()
        XCTAssertTrue(watch.shouldPing(at: 10))
        XCTAssertEqual(try XCTUnwrap(watch.pingServed(at: 11.09)), 1.09, accuracy: 1e-9)
        XCTAssertNil(watch.pingServed(at: 11.2))
        XCTAssertEqual(MainThreadHitchWatch.hitchAfterSeconds, 0.5)
        XCTAssertEqual(MainThreadHitchWatch.pingIntervalSeconds, 0.25)
    }

    func testOneLinePerHitchNotPerPing() {
        var watch = MainThreadHitchWatch()
        XCTAssertTrue(watch.shouldPing(at: 10))
        // The main thread is held: the ticks of the next 2 s send no ping of their own.
        for tick in 1...8 {
            XCTAssertFalse(watch.shouldPing(at: 10 + Double(tick) * 0.25))
        }
        var lines = 0
        if watch.pingServed(at: 12.1) != nil { lines += 1 }
        XCTAssertEqual(lines, 1)
        XCTAssertTrue(watch.shouldPing(at: 12.25), "the next ping goes once the held one was served")
        XCTAssertNil(watch.pingServed(at: 12.3))
    }

    func testAPauseForgetsTheHeldPing() {
        // The app went inactive: a ping that waits through the background is no hitch.
        var watch = MainThreadHitchWatch()
        XCTAssertTrue(watch.shouldPing(at: 10))
        watch.reset()
        XCTAssertNil(watch.pingServed(at: 40))
        XCTAssertTrue(watch.shouldPing(at: 40))
    }

    func testTheLineSaysHowLongAndTheLastStep() {
        let line = MainThreadHitchWatch.line(heldSeconds: 1.094, step: "look of candidate", stepSecondsBefore: 0.31)
        XCTAssertEqual(line, "MAIN THREAD HELD 1.09 s, last step: look of candidate, set 0.31 s before the ping")
        XCTAssertEqual(
            MainThreadHitchWatch.line(heldSeconds: 0.8, step: "vent saved", stepSecondsBefore: -0.2),
            "MAIN THREAD HELD 0.80 s, last step: vent saved, set while the main thread was held"
        )
        XCTAssertEqual(MainThreadHitchWatch.line(heldSeconds: 0.62, step: nil, stepSecondsBefore: nil), "MAIN THREAD HELD 0.62 s, last step: none named")
    }

    func testTheLastStepIsKept() throws {
        let steps = AppSteps()
        XCTAssertNil(steps.last)
        steps.set("candidate list opened", at: 5)
        steps.set("vent saved", at: 7)
        let last = try XCTUnwrap(steps.last)
        XCTAssertEqual(last.name, "vent saved")
        XCTAssertEqual(last.uptime, 7)
    }
}
