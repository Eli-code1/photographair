import XCTest
@testable import IndoorAirMapperCore

/// Audit SCAN-3, the rest (task 100): a moment the app is inactive during a scan that is shorter than the margin of
/// task 91 (0.2 s) counted as an interruption, and the vent search and the samples stopped until Finish. Now a frame
/// that is as young as a running camera's when the app is active again is watched for a second: a camera that kept
/// running goes on delivering frames, and one that stopped can't deliver new ones that soon (the first frame after a
/// run of the session came 0.42 s after it), so its frames grow old and the moment counts as an interruption then.
final class ShortInactiveMomentTests: XCTestCase {
    private let inactiveSince: TimeInterval = 100

    // MARK: - When the app is active again

    func testAFrameSeenWhileInactiveDecidesAtOnceAsBefore() {
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: true, newestFrameTimestamp: 99, inactiveSince: inactiveSince, now: 101),
            .keptRunning
        )
    }

    func testAMomentUnderTheMarginWithAYoungFrameIsWatched() {
        // 0.15 s inactive, the newest frame 0.02 s old: the camera may have kept running.
        let verdict = CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: 100.13, inactiveSince: inactiveSince, now: 100.15)
        XCTAssertEqual(verdict, .watchUntil(100.15 + CameraLiveness.watchAfterComingBackSeconds))
    }

    func testAMomentUnderTheMarginWithAnOldFrameIsAnInterruption() {
        // The newest frame is 0.12 s old after 0.15 s: frames stopped while the app was inactive.
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: 100.03, inactiveSince: inactiveSince, now: 100.15),
            .interrupted
        )
    }

    func testAFrameFromAfterTheMarginReadOnlyAtTheReturnIsWatchedToo() {
        // Review of task 91, item 12: the camera may have stopped later in the moment, or restarted just before the read.
        let verdict = CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: 100.45, inactiveSince: inactiveSince, now: 100.5)
        XCTAssertEqual(verdict, .watchUntil(100.5 + CameraLiveness.watchAfterComingBackSeconds))
    }

    /// Review 2 of task 100, finding A: the return's read is the watch's first look, so a frame already older than the
    /// stall limit there is a stall. About 0.6 s inactive, the camera stopped 0.25 s in: the frame is 0.38 s old at the
    /// return, from after the margin, and a restarted camera could deliver a fresh one before a late first look.
    func testAFrameAlreadyStalledAtTheReturnIsAnInterruption() {
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: 100.25, inactiveSince: inactiveSince, now: 100.63),
            .interrupted
        )
        // Just under the stall limit it is still watched.
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: 100.40, inactiveSince: inactiveSince, now: 100.63),
            .watchUntil(100.63 + CameraLiveness.watchAfterComingBackSeconds)
        )
    }

    func testNoFrameOrAFrameAheadOfTheClockIsAnInterruption() {
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: nil, inactiveSince: inactiveSince, now: 100.1),
            .interrupted
        )
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: 102, inactiveSince: inactiveSince, now: 100.1),
            .interrupted
        )
        XCTAssertEqual(
            CameraLiveness.verdictWhenActiveAgain(framesSeenWhileInactive: false, newestFrameTimestamp: .nan, inactiveSince: inactiveSince, now: 100.1),
            .interrupted
        )
    }

    // MARK: - The watch after the return

    func testFramesThatKeepComingForTheWholeWatchMeanTheCameraKeptRunning() {
        let until: TimeInterval = 101.15
        var now: TimeInterval = 100.15
        while now < until {
            // A running camera: the newest frame is at most 0.05 s old (measured on an iPad Pro).
            XCTAssertNil(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: now - 0.05, now: now, until: until, previousLook: now - 0.015), "\(now)")
            now += 0.015
        }
        XCTAssertEqual(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: until - 0.02, now: until, until: until, previousLook: until - 0.015), .keptRunning)
    }

    func testFramesThatStopDuringTheWatchMeanAnInterruption() {
        // The camera stopped at 100.12, just before the return at 100.15, and needs time to start again.
        let until: TimeInterval = 101.15
        XCTAssertNil(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: 100.12, now: 100.3, until: until, previousLook: 100.3 - 0.015))
        XCTAssertEqual(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: 100.12, now: 100.4, until: until, previousLook: 100.4 - 0.015), .interrupted)
    }

    func testAStallIsAnInterruptionEvenAtTheEndOfTheWatch() {
        XCTAssertEqual(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: 100.5, now: 101.2, until: 101.15, previousLook: 101.2 - 0.015), .interrupted)
        XCTAssertEqual(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: nil, now: 100.3, until: 101.15, previousLook: 100.3 - 0.015), .interrupted)
        XCTAssertEqual(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: 103, now: 100.3, until: 101.15, previousLook: 100.3 - 0.015), .interrupted)
    }

    /// Review of task 100, item 2: two looks more than 0.17 s apart (the main thread was held up) can't vouch that the
    /// camera never stopped and restarted in between, so the moment counts as an interruption.
    func testAGapBetweenTwoLooksTheWatchCantVouchForIsAnInterruption() {
        let until: TimeInterval = 101.15
        XCTAssertEqual(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: 100.68, now: 100.7, until: until, previousLook: 100.5), .interrupted)
        XCTAssertNil(CameraLiveness.verdictWhileWatching(newestFrameTimestamp: 100.68, now: 100.7, until: until, previousLook: 100.55))
        XCTAssertEqual(
            CameraLiveness.largestGapBetweenLooksSeconds,
            0.42 - CameraLiveness.stallAfterComingBackSeconds, accuracy: 1e-9,
            "the time from a stall showing to a restarted camera's first frame"
        )
    }

    /// A stop is seen before a restarted camera's first frame can arrive, so no frame from after a possible change of
    /// the world's origin is read as from the same capture.
    func testAStallIsSeenSoonerThanACameraCanStartAgain() {
        XCTAssertLessThan(CameraLiveness.stallAfterComingBackSeconds + CameraLiveness.runningFrameAgeSeconds, 0.42)
        XCTAssertGreaterThan(CameraLiveness.stallAfterComingBackSeconds, 0.05 * 3, "well above a running camera's frame age")
    }
}
