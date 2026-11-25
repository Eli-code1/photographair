import XCTest
@testable import IndoorAirMapperCore

/// Task 91: what happens between Finish and the completion screen, and around short moments the
/// app is not active. From the bug hunt of the scan of 2026-11-24 (bugs 3 to 6).
final class ScanProcessingMomentsTests: XCTestCase {
    // MARK: - Bug 3: the vent search rests while the room is worked out

    func testThePausedVentSearchReadsNoFrame() {
        // In both developer self tests that tapped Finish while the vent model still loaded, the camera stopped
        // 1.3 to 2.3 s after Finish. The vent search went on reading frames through the processing.
        let decision = HVACPipelinePolicy.decide(
            isPaused: true, isDetectionRunning: false, isSamplingAllowed: true, activeRoomMatches: true,
            trackingIsNormal: true, frameIsNew: true
        )
        XCTAssertEqual(decision, .skipPaused)
        XCTAssertEqual(
            HVACPipelinePolicy.decide(
                isPaused: false, isDetectionRunning: false, isSamplingAllowed: true, activeRoomMatches: true,
                trackingIsNormal: true, frameIsNew: true
            ),
            .process
        )
    }

    // MARK: - Bug 4: the samples of the capture are the evidence of the scan

    func testTheCheckOfTheScanUsesTheCaptureWhenThePlaceWasLostOnlyAfterFinish() {
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: true, frameHeldThroughTheCapture: true), .captureAndNow)
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: true, frameHeldThroughTheCapture: false), .captureAndNow)
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: false, frameHeldThroughTheCapture: true), .captureOnly)
        XCTAssertEqual(ScanRules.samplesForTheCheckOfTheScan(frameKeptAfterProcessing: false, frameHeldThroughTheCapture: false), .notChecked)
    }

    func testTheDelayedCheckLooksForSeveralSeconds() {
        // It used to judge one camera frame by the rule of a scan: one wall direction, or a cluttered corner
        // called serious from a single look.
        XCTAssertGreaterThanOrEqual(ScanRules.delayedCheckSeconds, FrameVerificationRules.minimumSeconds)
        XCTAssertLessThanOrEqual(ScanRules.delayedCheckSeconds, FrameVerificationRules.timeLimitSeconds)
        XCTAssertGreaterThanOrEqual(ScanRules.delayedCheckSeconds / FrameVerificationRules.secondsBetweenSamples, 4)
    }

    // MARK: - Bug 5: a short moment the app is inactive

    func testAFrameTakenWhileTheAppWasInactiveShowsTheCameraKeptRunning() {
        // The poll ran every 0.5 s during a capture, so a moment under about 0.7 s had no poll inside it. Now the
        // newest frame is read once more when the app is active again.
        let inactiveSince: TimeInterval = 100
        XCTAssertTrue(CameraLiveness.framesKeptComing(newestFrameTimestamp: 100.45, inactiveSince: inactiveSince, now: 100.5))
        XCTAssertFalse(CameraLiveness.framesKeptComing(newestFrameTimestamp: 100.1, inactiveSince: inactiveSince, now: 100.5), "just after it went inactive")
        XCTAssertFalse(CameraLiveness.framesKeptComing(newestFrameTimestamp: 99.9, inactiveSince: inactiveSince, now: 100.5), "from before")
        XCTAssertFalse(CameraLiveness.framesKeptComing(newestFrameTimestamp: nil, inactiveSince: inactiveSince, now: 100.5))
        XCTAssertFalse(CameraLiveness.framesKeptComing(newestFrameTimestamp: 101.5, inactiveSince: inactiveSince, now: 100.5), "ahead of the clock")
    }

    // MARK: - Bug 6: the wait for the room scanner counts only while the app is active

    func testLeavingTheAppPausesTheWaitAndComingBackStartsAFreshOne() {
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .appLeft, isWatching: true, isPaused: false, isResolved: false), .pause)
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .appCameBack, isWatching: false, isPaused: true, isResolved: false), .restart)
    }

    func testLeavingOrComingBackWithoutAWaitChangesNothing() {
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .appLeft, isWatching: false, isPaused: false, isResolved: false), .keep)
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .appCameBack, isWatching: false, isPaused: false, isResolved: false), .keep)
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .appLeft, isWatching: true, isPaused: false, isResolved: true), .keep)
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .appCameBack, isWatching: false, isPaused: true, isResolved: true), .keep)
    }

    func testASignOfLifeWhileTheAppIsAwayWaitsForTheApp() {
        // RoomPlan can't work in the background. A sign of life that comes while the app is away leaves the wait
        // paused; coming back starts it.
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .captureEnded, isWatching: false, isPaused: true, isResolved: false), .keep)
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .finishTapped, isWatching: false, isPaused: true, isResolved: false), .keep)
    }
}
