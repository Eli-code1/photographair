import XCTest
@testable import IndoorAirMapperCore

/// Whether the camera really runs. Measured on an iPad Pro (M4): a session can stop delivering
/// frames with no callback, and its last frame stays readable with tracking "normal". The age
/// of the newest frame is the only thing that tells.
final class CameraLivenessTests: XCTestCase {
    func testARunningCameraIsLive() {
        // Measured while the camera ran: the newest frame was 0.05 s old.
        XCTAssertTrue(CameraLiveness.isLive(newestFrameAgeSeconds: 0.05))
        XCTAssertTrue(CameraLiveness.isLive(newestFrameAgeSeconds: 1.0))
    }

    func testAnOldFrameIsNotLive() {
        // Measured after the session had stopped: 1.11 s, then 2.95 s.
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: 1.11))
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: 2.95))
    }

    func testNoFrameIsNotLive() {
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: nil))
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: .nan))
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: .infinity))
    }

    func testAFrameThatIsALittleAheadOfTheClockIsLive() {
        // The two clocks are read at different moments.
        XCTAssertTrue(CameraLiveness.isLive(newestFrameAgeSeconds: -0.01))
    }

    // MARK: - The session stopped without the app

    func testFramesThatStopArrivingMeanTheSessionStopped() {
        XCTAssertTrue(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: 1.11, freshFramesSeenSinceLastRun: true, isAppActive: true))
    }

    func testARunningCameraHasNotStopped() {
        XCTAssertFalse(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: 0.05, freshFramesSeenSinceLastRun: true, isAppActive: true))
        XCTAssertFalse(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: 1.0, freshFramesSeenSinceLastRun: true, isAppActive: true))
    }

    func testAtTheStartOfAScanAnOldFrameIsNoAlarm() {
        // The session was just run. The frame that is readable is from before the reset, or
        // there is none yet.
        XCTAssertFalse(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: 40, freshFramesSeenSinceLastRun: false, isAppActive: true))
        XCTAssertFalse(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: nil, freshFramesSeenSinceLastRun: false, isAppActive: true))
    }

    func testInTheFirstSecondsAfterARunNothingIsReported() {
        // A session that is being started may deliver a few frames and pause before it runs.
        XCTAssertFalse(CameraLiveness.hasStoppedByItself(
            newestFrameAgeSeconds: 1.5, freshFramesSeenSinceLastRun: true, isAppActive: true, secondsSinceLastRun: 2.9
        ))
        XCTAssertTrue(CameraLiveness.hasStoppedByItself(
            newestFrameAgeSeconds: 1.5, freshFramesSeenSinceLastRun: true, isAppActive: true, secondsSinceLastRun: 3
        ))
        XCTAssertEqual(CameraLiveness.startGraceSeconds, 3)
    }

    func testFramesThatDisappearAfterTheyArrivedMeanTheSessionStopped() {
        XCTAssertTrue(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: nil, freshFramesSeenSinceLastRun: true, isAppActive: true))
    }

    func testWhileTheAppIsNotActiveTheCameraIsOffAnyway() {
        // iPadOS stops the camera in the background. That interruption is handled by itself.
        XCTAssertFalse(CameraLiveness.hasStoppedByItself(newestFrameAgeSeconds: 30, freshFramesSeenSinceLastRun: true, isAppActive: false))
    }

    func testAFrameIsFreshWhenItWasCapturedAfterTheRun() {
        XCTAssertTrue(CameraLiveness.isFresh(frameTimestamp: 100.02, lastRunTime: 100))
        XCTAssertFalse(CameraLiveness.isFresh(frameTimestamp: 99.9, lastRunTime: 100))
        XCTAssertFalse(CameraLiveness.isFresh(frameTimestamp: .nan, lastRunTime: 100))
    }

    func testTheLimitIsOneSecond() {
        XCTAssertEqual(CameraLiveness.stoppedAfterSeconds, 1.0)
    }

    // MARK: - The state machine

    func testASessionThatStoppedByItselfLeavesTheFrameUnverified() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        let onOrigin = WorldFrameEvent.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(onOrigin, at: 20.1 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .held)

        // The manager reports a session that stopped as an interruption.
        _ = machine.handle(.interrupted, at: 30)
        XCTAssertNotEqual(machine.state, .held)
        // The way back: the configuration is run again, the marker is read, and then the
        // position has to be confirmed against the room.
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 40)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(onOrigin, at: 40.1 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .unverified)
        _ = machine.handle(.physicalVerification(passed: true), at: 45)
        XCTAssertEqual(machine.state, .held)
    }
}

extension CameraLivenessTests {
    func testAFrameFarAheadOfTheClockIsNotLive() {
        // The age is the difference of two clocks. If they ever ran apart, every frame would
        // read as young, and a camera that stopped would never be noticed.
        XCTAssertTrue(CameraLiveness.isLive(newestFrameAgeSeconds: -0.5))
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: -0.6))
        XCTAssertFalse(CameraLiveness.isLive(newestFrameAgeSeconds: -3600))
        XCTAssertEqual(CameraLiveness.largestSecondsAheadOfTheClock, 0.5)
    }

    // MARK: - Task 83: a moment the app is inactive during a scan

    func testDuringAScanAnInactiveMomentWithTheCameraRunningIsNoInterruption() {
        XCTAssertFalse(CameraLiveness.inactiveMomentInterrupts(isCapturing: true, framesKeptComing: true))
    }

    func testDuringAScanAnInactiveMomentWithTheCameraStoppedIsAnInterruption() {
        XCTAssertTrue(CameraLiveness.inactiveMomentInterrupts(isCapturing: true, framesKeptComing: false))
    }

    func testOutsideAScanEveryInactiveMomentIsAnInterruptionAsBefore() {
        XCTAssertTrue(CameraLiveness.inactiveMomentInterrupts(isCapturing: false, framesKeptComing: true))
        XCTAssertTrue(CameraLiveness.inactiveMomentInterrupts(isCapturing: false, framesKeptComing: false))
    }
}
