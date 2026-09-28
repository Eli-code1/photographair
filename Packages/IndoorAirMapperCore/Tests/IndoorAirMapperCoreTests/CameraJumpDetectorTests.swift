import XCTest
import simd
@testable import IndoorAirMapperCore

/// A jump is a break between two frames that follow each other, about 1/60 s apart. What a
/// person does with the iPad in half a second is movement, however fast.
///
/// Seen in the field: while the owner simply walked, the frame went from held to lost twice in
/// one minute. The check compared poses half a second apart and allowed 0.8 m and 65 degrees.
final class CameraJumpDetectorTests: XCTestCase {
    private let frameSeconds = 1.0 / 60.0

    private func pose(position: SIMD3<Float>, yawDegrees: Float = 0, pitchDegrees: Float = 0, rollDegrees: Float = 0) -> simd_float4x4 {
        let yaw = simd_quatf(angle: yawDegrees * .pi / 180, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatf(angle: pitchDegrees * .pi / 180, axis: SIMD3(1, 0, 0))
        let roll = simd_quatf(angle: rollDegrees * .pi / 180, axis: SIMD3(0, 0, 1))
        var matrix = simd_float4x4(yaw * pitch * roll)
        matrix.columns.3 = SIMD4(position, 1)
        return matrix
    }

    /// Feeds frames at 60 per second and returns the jumps that were reported.
    private func jumps(seconds: Double, startingAt start: Double = 100, pose: (Double) -> simd_float4x4) -> [CameraJump] {
        var detector = CameraJumpDetector()
        var found: [CameraJump] = []
        for index in 0..<Int(seconds / frameSeconds) {
            let time = Double(index) * frameSeconds
            if let jump = detector.observe(pose: pose(time), frameTime: start + time) {
                found.append(jump)
            }
        }
        return found
    }

    // MARK: - Movement of a person

    func testASlowWalkIsNoJump() {
        let found = jumps(seconds: 5) { time in
            let bob = Float(sin(time * 2 * .pi * 2)) * 0.03
            return self.pose(position: SIMD3(Float(time) * 1.2, 1.3 + bob, 0), yawDegrees: Float(time) * 30)
        }
        XCTAssertEqual(found, [])
    }

    func testAFastTurnIsNoJump() {
        // Half a turn in half a second.
        let found = jumps(seconds: 0.5) { time in
            self.pose(position: SIMD3(0, 1.3, 0), yawDegrees: Float(time) * 360)
        }
        XCTAssertEqual(found, [])
    }

    func testAnArmSwingIsNoJump() {
        // The iPad is swung down to the side: 3 m/s at the fastest, tilting 250 degrees per second.
        let found = jumps(seconds: 0.6) { time in
            let swing = Float(sin(time / 0.6 * .pi))
            return self.pose(position: SIMD3(0.4 * swing, 1.3 - Float(time) * 1.5, Float(time) * 2.5), pitchDegrees: -Float(time) * 250)
        }
        XCTAssertEqual(found, [])
    }

    func testTwistingTheIPadWhileItPointsAtTheFloorIsNoJump() {
        // Pointing down, a twist of the wrist is a turn about the vertical axis.
        let found = jumps(seconds: 0.5) { time in
            self.pose(position: SIMD3(0, 1.0, 0), pitchDegrees: -85, rollDegrees: Float(time) * 200)
        }
        XCTAssertEqual(found, [])
    }

    func testFramesThatArriveLateAreNoJump() {
        // The app was busy: three frames 0.05 s apart while the person walks fast.
        var detector = CameraJumpDetector()
        for index in 0..<3 {
            let time = Double(index) * 0.05
            let jump = detector.observe(pose: pose(position: SIMD3(Float(time) * 2, 1.3, 0), yawDegrees: Float(time) * 150), frameTime: 100 + time)
            XCTAssertNil(jump)
        }
    }

    // MARK: - A frame that changed

    func testAJumpOf30CentimetersBetweenTwoFramesIsFound() {
        let found = jumps(seconds: 2) { time in
            let shift: Float = time >= 1 ? 0.3 : 0
            return self.pose(position: SIMD3(Float(time) * 0.8 + shift, 1.3, 0), yawDegrees: Float(time) * 20)
        }
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.movedMeters ?? 0, 0.3 + 0.8 / 60, accuracy: 0.01)
        XCTAssertEqual(found.first?.seconds ?? 0, frameSeconds, accuracy: 0.001)
        XCTAssertEqual(found.first?.exceeded, .position)
    }

    func testTheJumpFromTheFieldIsFound() {
        // 0.46 m down and 1.16 m to the side.
        let found = jumps(seconds: 2) { time in
            let shift: SIMD3<Float> = time >= 1 ? SIMD3(1.16, -0.46, 0) : .zero
            return self.pose(position: SIMD3(0, 1.3, 0) + shift)
        }
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.movedMeters ?? 0, 1.248, accuracy: 0.01)
    }

    func testAFrameThatTurnedBetweenTwoFramesIsFound() {
        let found = jumps(seconds: 2) { time in
            self.pose(position: SIMD3(0, 1.3, 0), yawDegrees: time >= 1 ? 78 : 0)
        }
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.turnedDegrees ?? 0, 78, accuracy: 0.5)
        XCTAssertEqual(found.first?.exceeded, .rotation)
    }

    func testAfterAJumpTheNewPoseIsTheReference() {
        // One jump is reported once, not on every frame after it.
        let found = jumps(seconds: 3) { time in
            self.pose(position: SIMD3(time >= 1 ? 0.5 : 0, 1.3, 0))
        }
        XCTAssertEqual(found.count, 1)
    }

    // MARK: - What is not compared

    func testPosesFarApartInTimeAreNotCompared() {
        // Half a second apart nothing can be told: 0.8 m is a fast step.
        var detector = CameraJumpDetector()
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: 100))
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(0.8, 0, 0), yawDegrees: 70), frameTime: 100.5))
        // The pose after the gap is the reference for the next frame.
        XCTAssertNotNil(detector.observe(pose: pose(position: SIMD3(1.4, 0, 0), yawDegrees: 70), frameTime: 100.5 + frameSeconds))
    }

    func testTheSameFrameTwiceIsNotCompared() {
        var detector = CameraJumpDetector()
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: 100))
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(2, 0, 0)), frameTime: 100))
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(2, 0, 0)), frameTime: 99))
    }

    func testTheMoveOfTheOriginByTheAppIsNoJump() {
        // Measured with a carried iPad: running the configuration moved the origin by 0.29 to
        // 2.30 m, and the marker put it back. Both show as breaks in the camera pose.
        var detector = CameraJumpDetector()
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: 100))
        detector.appChangedTheFrame(atFrameTime: 100, by: .runningTheSession)
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(0.87, 0, 0)), frameTime: 100 + frameSeconds))
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: 100.4))
    }

    func testAfterTheQuietTimeAndTheQuietFramesBreaksCountAgain() {
        var detector = CameraJumpDetector()
        detector.appChangedTheFrame(atFrameTime: 100, by: .runningTheSession)
        var time = 100.0
        let frames = Int(WorldFrameConstants.cameraJumpQuietSecondsAfterRun / frameSeconds) + 2
        for _ in 0..<frames {
            time += frameSeconds
            XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: time))
        }
        XCTAssertNotNil(detector.observe(pose: pose(position: SIMD3(0.5, 0, 0)), frameTime: time + frameSeconds))
    }

    func testTheRecordedSwitchAfterAWalkedScanIsNoJump() {
        // From the recording on the iPad: the configuration was run at 46.986 with the camera
        // 2.30 m from the origin. The first frame afterwards came at 47.403, in a frame whose
        // origin was at the camera (the pose had moved by 2.347 m). The marker was 2.298 m off,
        // and the origin was put back at once. The next frame, at 47.420, had moved by 2.350 m.
        var detector = CameraJumpDetector()
        let carried = pose(position: SIMD3(2.30, 0.1, 0.45))
        var time = 46.0
        while time < 46.986 {
            XCTAssertNil(detector.observe(pose: carried, frameTime: time))
            time += frameSeconds
        }
        detector.appChangedTheFrame(atFrameTime: 46.986, by: .runningTheSession)
        // A last frame of the old configuration can still arrive.
        XCTAssertNil(detector.observe(pose: carried, frameTime: 46.99))
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(0.002, 0, 0.001)), frameTime: 47.403))
        detector.appChangedTheFrame(atFrameTime: 47.403, by: .movingTheOrigin)
        XCTAssertNil(detector.observe(pose: carried, frameTime: 47.420))
        time = 47.420
        for _ in 0..<120 {
            time += frameSeconds
            XCTAssertNil(detector.observe(pose: carried, frameTime: time))
        }
    }

    func testAChangeThatShowsLateIsStillNoJump() {
        // The session delivers nothing for a while after the run, longer than the quiet time.
        // The break then shows within the first frames that arrive.
        var detector = CameraJumpDetector()
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(2.3, 0, 0)), frameTime: 100))
        detector.appChangedTheFrame(atFrameTime: 100, by: .runningTheSession)
        let late = 100 + WorldFrameConstants.cameraJumpQuietSecondsAfterRun + 0.5
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(2.3, 0, 0)), frameTime: late))
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(2.3, 0, 0)), frameTime: late + frameSeconds))
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: late + 2 * frameSeconds))
    }

    func testTheSwitchAfterAWalkedScanEndsHeld() {
        // The same recording for the state machine: no jump is reported, so the marker alone
        // decides, as after every scan.
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 46.986)
        let farOff = WorldFrameDeviation(positionMeters: 2.297619, yawDegrees: 0)
        XCTAssertEqual(machine.handle(.markerRead(deviation: farOff, cameraJumped: false), at: 47.403), .correctOrigin)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 47.42 + Double(index) * 0.017)
        }
        XCTAssertEqual(machine.state, .held)
    }

    func testResetForgetsTheReference() {
        var detector = CameraJumpDetector()
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: 100))
        detector.reset()
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(3, 0, 0)), frameTime: 100 + frameSeconds))
    }

    func testAPoseThatIsNotANumberIsAJump() {
        var detector = CameraJumpDetector()
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: 100))
        XCTAssertNotNil(detector.observe(pose: pose(position: SIMD3(.nan, 0, 0)), frameTime: 100 + frameSeconds))
    }

    // MARK: - Limits

    func testTheLimitsAreGenerousForAPersonAndEasyToChange() {
        XCTAssertEqual(WorldFrameConstants.cameraJumpAllowanceMeters, 0.05)
        XCTAssertEqual(WorldFrameConstants.fastestPlausibleSpeedMetersPerSecond, 5)
        XCTAssertEqual(WorldFrameConstants.cameraTurnAllowanceDegrees, 5)
        XCTAssertEqual(WorldFrameConstants.fastestPlausibleTurnDegreesPerSecond, 720)
        XCTAssertEqual(WorldFrameConstants.cameraJumpLongestIntervalSeconds, 0.1)
        XCTAssertEqual(WorldFrameConstants.cameraJumpQuietSecondsAfterRun, 1.0)
        XCTAssertEqual(WorldFrameConstants.cameraJumpQuietFramesAfterRun, 5)
        XCTAssertEqual(WorldFrameConstants.cameraJumpQuietSecondsAfterOriginMove, 0.3)
        XCTAssertEqual(WorldFrameConstants.cameraJumpQuietFramesAfterOriginMove, 3)
    }

    func testTheLimitsGrowWithTheTimeBetweenTheFrames() {
        let limits = CameraJumpCheck.limits(seconds: 0.05)
        XCTAssertEqual(limits.meters, 0.05 + 5 * 0.05, accuracy: 0.0001)
        XCTAssertEqual(limits.degrees, 5 + 720 * 0.05, accuracy: 0.001)
    }

    func testTurningIsMeasuredAsTheWholeRotation() {
        // Tilting counts too. A frame cannot tilt, but a break in the pose is a break.
        let change = CameraJumpCheck.change(before: pose(position: .zero, pitchDegrees: -30), after: pose(position: .zero, pitchDegrees: 10))
        XCTAssertEqual(change?.degrees ?? 0, 40, accuracy: 0.1)
    }

    // MARK: - What the state machine does with a jump

    private func heldAfterScan() -> WorldFrameStateMachine {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 20.1 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .held)
        return machine
    }

    func testAJumpWithTheMarkerInPlaceAsksForTheRoomCheckAndDoesNotLoseTheFrame() {
        var machine = heldAfterScan()
        let onOrigin = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0)

        XCTAssertEqual(machine.handle(.markerRead(deviation: onOrigin, cameraJumped: true), at: 30), .none)

        XCTAssertEqual(machine.state, .unverified)
        XCTAssertFalse(machine.hasGivenUp)
        _ = machine.handle(.physicalVerification(passed: true), at: 35)
        XCTAssertEqual(machine.state, .held)
    }
}

extension CameraJumpDetectorTests {
    /// When the frame is lost after all, the text names the one thing to do.
    func testTheTextForALostFrameNamesTheOneButton() {
        XCTAssertEqual(
            WorldFrameTexts.message(for: .lost, hasGivenUp: false),
            "The iPad lost its position in the room. Your room scan and everything you placed are saved.\n\n"
                + "Tap Try Again, then look around slowly at the walls and the floor."
        )
        XCTAssertTrue(WorldFrameTexts.offersTryAgain(for: .lost, hasGivenUp: false))
    }
}

extension CameraJumpDetectorTests {
    func testAJumpWithAMarkerThatMovedALittleAsksForTheRoomCheckToo() {
        // ARKit snapped its map: the marker is 1 cm off, the camera pose broke by more.
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 20.1 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .held)

        let aLittleOff = WorldFrameDeviation(positionMeters: 0.01, yawDegrees: 0)
        _ = machine.handle(.markerRead(deviation: aLittleOff, cameraJumped: true), at: 30)

        XCTAssertEqual(machine.state, .unverified)
    }

    func testAJumpWithAMarkerThatMovedFarIsCorrectedAndAsksForTheRoomCheck() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 20.1 + Double(index) * 0.02)
        }

        let farOff = WorldFrameDeviation(positionMeters: 0.4, yawDegrees: 0)
        XCTAssertEqual(machine.handle(.markerRead(deviation: farOff, cameraJumped: true), at: 30), .correctOrigin)

        XCTAssertEqual(machine.state, .unverified)
    }
}

extension CameraJumpDetectorTests {
    /// The two rules of the quiet window, each by itself.
    func testTheTimeAloneDoesNotEndTheQuiet() {
        // The time is over, but only two frames have arrived since.
        var detector = CameraJumpDetector()
        detector.appChangedTheFrame(atFrameTime: 100, by: .movingTheOrigin)
        let late = 100 + WorldFrameConstants.cameraJumpQuietSecondsAfterOriginMove + 0.2
        XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: late))
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(0.5, 0, 0)), frameTime: late + frameSeconds))
    }

    func testTheFramesAloneDoNotEndTheQuiet() {
        // Five frames have arrived, but the time is not over.
        var detector = CameraJumpDetector()
        detector.appChangedTheFrame(atFrameTime: 100, by: .runningTheSession)
        var time = 100.0
        for _ in 0..<(WorldFrameConstants.cameraJumpQuietFramesAfterRun + 3) {
            time += frameSeconds
            XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: time))
        }
        XCTAssertLessThan(time, 100 + WorldFrameConstants.cameraJumpQuietSecondsAfterRun)
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(0.5, 0, 0)), frameTime: time + frameSeconds))
    }

    func testAfterTheOriginWasPutBackTheQuietIsShort() {
        // Recorded: the pose showed the corrected origin in the next frame, 17 ms later.
        var detector = CameraJumpDetector()
        detector.appChangedTheFrame(atFrameTime: 100, by: .movingTheOrigin)
        var time = 100.0
        while time < 100.35 {
            time += frameSeconds
            XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: time))
        }
        XCTAssertNotNil(detector.observe(pose: pose(position: SIMD3(0.5, 0, 0)), frameTime: time + frameSeconds))
    }

    func testAShortQuietDoesNotCutALongOneShort() {
        // The origin is put back 0.4 s after a run. The quiet of the run still holds.
        var detector = CameraJumpDetector()
        detector.appChangedTheFrame(atFrameTime: 100, by: .runningTheSession)
        detector.appChangedTheFrame(atFrameTime: 100.4, by: .movingTheOrigin)
        var time = 100.4
        while time < 100.9 {
            time += frameSeconds
            XCTAssertNil(detector.observe(pose: pose(position: .zero), frameTime: time))
        }
        XCTAssertNil(detector.observe(pose: pose(position: SIMD3(0.5, 0, 0)), frameTime: time + frameSeconds))
    }
}
