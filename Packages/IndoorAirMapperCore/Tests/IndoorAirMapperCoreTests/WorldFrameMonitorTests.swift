import XCTest
import simd
@testable import IndoorAirMapperCore

final class WorldFrameMonitorTests: XCTestCase {
    private func pose(x: Float = 0, y: Float = 0, z: Float = 0, yawDegrees: Float = 0, pitchDegrees: Float = 0) -> simd_float4x4 {
        let yaw = simd_quatf(angle: yawDegrees * .pi / 180, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatf(angle: pitchDegrees * .pi / 180, axis: SIMD3(1, 0, 0))
        var matrix = simd_float4x4(yaw * pitch)
        matrix.columns.3 = SIMD4(x, y, z, 1)
        return matrix
    }

    private let onOrigin = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0)
    private let moved = WorldFrameDeviation(positionMeters: 1, yawDegrees: 0)

    // MARK: - Deviation

    func testIdenticalPosesDoNotDeviate() {
        let deviation = WorldFrameDeviation.between(expected: pose(x: 1, yawDegrees: 30), observed: pose(x: 1, yawDegrees: 30))
        XCTAssertEqual(deviation?.positionMeters ?? 1, 0, accuracy: 0.0001)
        XCTAssertEqual(deviation?.yawDegrees ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(deviation?.isWithinStableTolerance, true)
        XCTAssertEqual(deviation?.isAboveHeldTrigger, false)
    }

    func testPositionDeviationIsTheDistance() {
        let deviation = WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: pose(x: 0.3, z: -0.4))
        XCTAssertEqual(deviation?.positionMeters ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(deviation?.isWithinStableTolerance, false)
        XCTAssertEqual(deviation?.isAboveHeldTrigger, true)
    }

    func testYawDeviationIsMeasuredAboutTheVerticalAxisInBothDirections() {
        let left = WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: pose(yawDegrees: 78))
        let right = WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: pose(yawDegrees: -78))
        XCTAssertEqual(left?.yawDegrees ?? 0, 78, accuracy: 0.05)
        XCTAssertEqual(right?.yawDegrees ?? 0, 78, accuracy: 0.05)
        XCTAssertEqual(left?.isAboveHeldTrigger, true)
    }

    func testYawIsComparedAcrossTheHalfTurn() {
        let deviation = WorldFrameDeviation.between(expected: pose(yawDegrees: 179), observed: pose(yawDegrees: -179))
        XCTAssertEqual(deviation?.yawDegrees ?? 0, 2, accuracy: 0.05)
    }

    func testAPureYawJumpIsOutsideToleranceEvenWithoutAnyMove() {
        let deviation = WorldFrameDeviation.between(expected: pose(x: 2), observed: pose(x: 2, yawDegrees: 5))
        XCTAssertEqual(deviation?.positionMeters ?? 1, 0, accuracy: 0.0001)
        XCTAssertEqual(deviation?.isAboveHeldTrigger, true)
        XCTAssertEqual(deviation?.isWithinStableTolerance, false)
    }

    func testStableToleranceBoundaries() {
        let position = WorldFrameConstants.stablePositionToleranceMeters
        let yaw = WorldFrameConstants.stableYawToleranceDegrees
        XCTAssertTrue(WorldFrameDeviation(positionMeters: position * 0.9, yawDegrees: yaw * 0.9).isWithinStableTolerance)
        XCTAssertFalse(WorldFrameDeviation(positionMeters: position * 1.1, yawDegrees: 0).isWithinStableTolerance)
        XCTAssertFalse(WorldFrameDeviation(positionMeters: 0, yawDegrees: yaw * 1.1).isWithinStableTolerance)
    }

    func testTheStableToleranceIsAboveTheMeasuredJitterOfTheMarker() {
        // Measured on the device across the configuration change, iPad standing still:
        // 0.3 to 3.6 mm, median about 1.6 mm, in 16 runs.
        XCTAssertGreaterThan(WorldFrameConstants.stablePositionToleranceMeters, 0.0036)
        XCTAssertLessThan(WorldFrameConstants.stablePositionToleranceMeters, WorldFrameConstants.heldTriggerPositionMeters)
        XCTAssertLessThan(WorldFrameConstants.stableYawToleranceDegrees, WorldFrameConstants.heldTriggerYawDegrees)
    }

    func testHeldTriggerBoundaries() {
        let position = WorldFrameConstants.heldTriggerPositionMeters
        let yaw = WorldFrameConstants.heldTriggerYawDegrees
        XCTAssertFalse(WorldFrameDeviation(positionMeters: position * 0.9, yawDegrees: yaw * 0.9).isAboveHeldTrigger)
        XCTAssertTrue(WorldFrameDeviation(positionMeters: position * 1.1, yawDegrees: 0).isAboveHeldTrigger)
        XCTAssertTrue(WorldFrameDeviation(positionMeters: 0, yawDegrees: yaw * 1.1).isAboveHeldTrigger)
    }

    func testConstantsHaveTheRuledValues() {
        XCTAssertEqual(WorldFrameConstants.stablePositionToleranceMeters, 0.004)
        XCTAssertEqual(WorldFrameConstants.stableYawToleranceDegrees, 0.15)
        XCTAssertEqual(WorldFrameConstants.heldTriggerPositionMeters, 0.03)
        XCTAssertEqual(WorldFrameConstants.heldTriggerYawDegrees, 0.5)
        XCTAssertEqual(WorldFrameConstants.maximumCorrectionsInWindow, 5)
        XCTAssertEqual(WorldFrameConstants.smallestOffsetPositionMeters, 0.0001)
        XCTAssertEqual(WorldFrameConstants.smallestOffsetYawDegrees, 0.005)
        XCTAssertEqual(WorldFrameConstants.correctionWindowSeconds, 10)
    }

    func testWorstCasePositionErrorFollowsFromTheTrigger() {
        // Position trigger plus the distance from the scan origin times the tangent of the yaw trigger.
        XCTAssertEqual(WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: 0), 0.03, accuracy: 0.0001)
        XCTAssertEqual(WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: 4), 0.03 + 4 * tan(0.5 * .pi / 180), accuracy: 0.0001)
        XCTAssertEqual(WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: 8), 0.0998, accuracy: 0.001)
        XCTAssertEqual(WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: -3), 0.03, accuracy: 0.0001)
    }

    func testNonFinitePosesGiveNoDeviation() {
        var broken = matrix_identity_float4x4
        broken.columns.3.x = .nan
        XCTAssertNil(WorldFrameDeviation.between(expected: matrix_identity_float4x4, observed: broken))
        XCTAssertNil(WorldFrameDeviation.between(expected: broken, observed: matrix_identity_float4x4))
    }

    // MARK: - Camera jump

    func testASmallMoveInAShortTimeIsNotAJump() {
        XCTAssertFalse(CameraJumpCheck.isJump(before: pose(), after: pose(x: 0.04, yawDegrees: 3), seconds: 0.1))
    }

    func testAMeterInATenthOfASecondIsAJump() {
        XCTAssertTrue(CameraJumpCheck.isJump(before: pose(x: 1), after: pose(), seconds: 0.1))
    }

    func testAPureYawJumpIsAJump() {
        XCTAssertTrue(CameraJumpCheck.isJump(before: pose(x: 1), after: pose(x: 1, yawDegrees: 78), seconds: 1.0 / 60.0))
    }

    func testTheAllowanceGrowsWithTime() {
        XCTAssertTrue(CameraJumpCheck.isJump(before: pose(), after: pose(x: 1), seconds: 0.1))
        XCTAssertFalse(CameraJumpCheck.isJump(before: pose(), after: pose(x: 1), seconds: 2))
    }

    func testTiltingTheCameraIsNoJump() {
        XCTAssertFalse(CameraJumpCheck.isJump(before: pose(pitchDegrees: -30), after: pose(pitchDegrees: -20), seconds: 0.05))
    }

    func testNonsenseInputCountsAsAJump() {
        var broken = matrix_identity_float4x4
        broken.columns.3.y = .infinity
        XCTAssertTrue(CameraJumpCheck.isJump(before: pose(), after: broken, seconds: 0.1))
        XCTAssertTrue(CameraJumpCheck.isJump(before: pose(), after: pose(), seconds: .nan))
    }

    // MARK: - State machine

    private func heldMachine() -> WorldFrameStateMachine {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        return machine
    }

    /// Right after the configuration was changed. The first reading will be corrected whatever it shows.
    private func machineAfterConfigurationChange(at time: TimeInterval = 10) -> WorldFrameStateMachine {
        var machine = heldMachine()
        _ = machine.handle(.configurationChanged(hasMarker: true), at: time)
        return machine
    }

    /// Restoring, with the one systematic correction after the configuration change already made
    /// (at `time`). From here on every reading is judged by the stable tolerance.
    private func restoringMachine(at time: TimeInterval = 10) -> WorldFrameStateMachine {
        var machine = machineAfterConfigurationChange(at: time - 1)
        // The break in the camera pose that a run of the configuration causes is not reported
        // as a jump: the detector leaves out what the app did itself.
        _ = machine.handle(.markerRead(deviation: eightMillimeters, cameraJumped: false), at: time - 0.5)
        return machine
    }

    // MARK: The systematic correction after a configuration change

    func testAFirstReadingThatShowsNoOffsetYetDoesNotUseUpTheSystematicCorrection() {
        // Seen on the device: the first frame after the change can still be from before the
        // origin moved. The marker reads 0.00 mm there, and the move shows one frame later.
        var machine = machineAfterConfigurationChange(at: 10)
        XCTAssertEqual(machine.handle(reading(onOrigin), at: 10.05), .none)
        XCTAssertEqual(machine.handle(reading(eightMillimeters, cameraJumped: true), at: 10.07), .correctOrigin)
        // That was the expected correction, so five more are still allowed.
        var time = 10.07
        for _ in 0..<WorldFrameConstants.maximumCorrectionsInWindow {
            time += WorldFrameConstants.secondsBetweenCorrections + 0.05
            XCTAssertEqual(machine.handle(reading(eightMillimeters), at: time), .correctOrigin)
        }
        XCTAssertEqual(machine.state, .restoring)
    }

    func testReadingsWithoutAnyOffsetAfterAConfigurationChangeReachHeld() {
        var machine = machineAfterConfigurationChange(at: 10)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            XCTAssertEqual(machine.handle(reading(onOrigin), at: 10.05 + Double(index) * 0.02), .none)
        }
        XCTAssertEqual(machine.state, .held)
    }

    func testTheFirstReadingAfterAConfigurationChangeIsAlwaysCorrected() {
        for deviation in [WorldFrameDeviation(positionMeters: 0.0003, yawDegrees: 0), WorldFrameDeviation(positionMeters: 0, yawDegrees: 0.02), eightMillimeters, moved] {
            var machine = machineAfterConfigurationChange(at: 10)
            XCTAssertEqual(machine.handle(reading(deviation), at: 10.1), .correctOrigin, "\(deviation)")
            XCTAssertEqual(machine.state, .restoring)
        }
    }

    func testOnlyTheFirstReadingIsCorrectedWhateverItsSize() {
        var machine = machineAfterConfigurationChange(at: 10)
        _ = machine.handle(reading(eightMillimeters), at: 10.1)
        let small = WorldFrameDeviation(positionMeters: 0.002, yawDegrees: 0.1)
        XCTAssertEqual(machine.handle(reading(small), at: 10.5), .none)
    }

    func testTheSystematicCorrectionDoesNotCountAsAStableReading() {
        var machine = machineAfterConfigurationChange(at: 10)
        _ = machine.handle(reading(WorldFrameDeviation(positionMeters: 0.002, yawDegrees: 0)), at: 10.1)
        for index in 0..<(WorldFrameConstants.requiredStableReadings - 1) {
            _ = machine.handle(reading(onOrigin), at: 10.5 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .restoring)
        _ = machine.handle(reading(onOrigin), at: 11)
        XCTAssertEqual(machine.state, .held)
    }

    func testTheSystematicCorrectionDoesNotCountTowardTheOscillationGuard() {
        var machine = machineAfterConfigurationChange(at: 10)
        var time = 10.1
        XCTAssertEqual(machine.handle(reading(moved), at: time), .correctOrigin)
        for _ in 0..<WorldFrameConstants.maximumCorrectionsInWindow {
            time += WorldFrameConstants.secondsBetweenCorrections + 0.05
            XCTAssertEqual(machine.handle(reading(eightMillimeters), at: time), .correctOrigin)
            XCTAssertEqual(machine.state, .restoring)
        }
    }

    func testAMarkerThatWasNotCarriedAlongCannotVouchForTheFrame() {
        var machine = machineAfterConfigurationChange(at: 10)
        XCTAssertEqual(machine.handle(reading(onOrigin, cameraJumped: true), at: 10.1), .none)
        XCTAssertEqual(machine.state, .restoring)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(reading(onOrigin), at: 10.2 + Double(index) * 0.02)
        }
        // The position has to be confirmed against the room.
        XCTAssertEqual(machine.state, .unverified)
    }

    func testAfterAnInterruptionNothingIsCorrectedThatIsWithinTheStableTolerance() {
        // No configuration change, so there is no systematic move to correct.
        var machine = heldMachine()
        _ = machine.handle(.interrupted, at: 5)
        _ = machine.handle(.resumed, at: 6)
        let small = WorldFrameDeviation(positionMeters: 0.002, yawDegrees: 0.1)
        XCTAssertEqual(machine.handle(reading(small), at: 6.1), .none)
    }

    func testARetryRightAfterTheFrameWasLostStartsWithACleanHistory() {
        var machine = restoringMachine(at: 10)
        var time = 10.0
        for _ in 0...WorldFrameConstants.maximumCorrectionsInWindow {
            time += WorldFrameConstants.secondsBetweenCorrections + 0.05
            _ = machine.handle(reading(eightMillimeters), at: time)
        }
        XCTAssertEqual(machine.state, .lost)

        // The user tries again two seconds later: the configuration is run again.
        time += 2
        _ = machine.handle(.configurationChanged(hasMarker: true), at: time)
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: time + 0.1), .correctOrigin)
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: time + 0.5), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(reading(onOrigin), at: time + 1 + Double(index) * 0.02)
        }
        // The marker is steady again, but a marker that kept jumping cannot vouch for the frame.
        XCTAssertEqual(machine.state, .unverified)
    }

    // MARK: Readings while restoring and while held

    private func reading(_ deviation: WorldFrameDeviation, cameraJumped: Bool = false) -> WorldFrameEvent {
        .markerRead(deviation: deviation, cameraJumped: cameraJumped)
    }

    func testStartsWithoutAFrame() {
        XCTAssertEqual(WorldFrameStateMachine().state, .notEstablished)
    }

    func testBeginningARoomHoldsTheFrame() {
        XCTAssertEqual(heldMachine().state, .held)
    }

    func testEndingARoomReleasesTheFrameFromEveryState() {
        for var machine in [heldMachine(), restoringMachine()] {
            XCTAssertEqual(machine.handle(.roomEnded, at: 20), .none)
            XCTAssertEqual(machine.state, .notEstablished)
        }
    }

    func testReadingsWithoutARoomChangeNothing() {
        var machine = WorldFrameStateMachine()
        XCTAssertEqual(machine.handle(reading(moved), at: 1), .none)
        XCTAssertEqual(machine.state, .notEstablished)
    }

    func testHeldStaysHeldWhileTheMarkerIsInPlace() {
        var machine = heldMachine()
        XCTAssertEqual(machine.handle(reading(onOrigin), at: 1), .none)
        XCTAssertEqual(machine.state, .held)
    }

    func testADeviationWhileHeldStartsRestoringAndAsksForACorrection() {
        var machine = heldMachine()
        XCTAssertEqual(machine.handle(reading(moved), at: 1), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testAMissingMarkerWhileHeldStartsRestoring() {
        var machine = heldMachine()
        XCTAssertEqual(machine.handle(.markerMissing, at: 1), .none)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testAConfigurationChangeWithAMarkerStartsRestoring() {
        XCTAssertEqual(machineAfterConfigurationChange().state, .restoring)
        XCTAssertEqual(restoringMachine().state, .restoring)
    }

    func testAConfigurationChangeWithoutAMarkerLosesTheFrame() {
        var machine = heldMachine()
        _ = machine.handle(.configurationChanged(hasMarker: false), at: 1)
        XCTAssertEqual(machine.state, .lost)
    }

    // The offset that ARKit really produced on the device: a few millimeters, equal to the
    // distance of the camera from the origin. It is a real move of the origin, not noise.
    private let eightMillimeters = WorldFrameDeviation(positionMeters: 0.008, yawDegrees: 0)

    func testAnOffsetOfEightMillimetersWhileRestoringIsCorrected() {
        var machine = restoringMachine(at: 10)
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: 10.1), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testAnOffsetOfEightMillimetersDoesNotCountAsAStableReading() {
        var machine = restoringMachine(at: 10)
        for index in 0..<(WorldFrameConstants.requiredStableReadings * 2) {
            _ = machine.handle(reading(eightMillimeters), at: 10 + Double(index) * 0.02)
        }
        XCTAssertNotEqual(machine.state, .held)
    }

    func testASmallYawWhileRestoringIsCorrected() {
        var machine = restoringMachine(at: 10)
        let turned = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0.2)
        XCTAssertEqual(machine.handle(reading(turned), at: 10.1), .correctOrigin)
    }

    func testJitterOfTheMarkerCountsAsStable() {
        // 3.6 mm was the largest jitter measured on the device.
        var machine = restoringMachine(at: 10)
        let jitter = WorldFrameDeviation(positionMeters: 0.0036, yawDegrees: 0.1)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            XCTAssertEqual(machine.handle(reading(jitter), at: 10 + Double(index) * 0.02), .none)
        }
        XCTAssertEqual(machine.state, .held)
    }

    func testAnOffsetOfEightMillimetersWhileHeldIsLeftAlone() {
        // While held, small changes are ARKit refining its anchors. Chasing them would make
        // every position jitter.
        var machine = heldMachine()
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: 1), .none)
        XCTAssertEqual(machine.state, .held)
    }

    func testAnOffsetOfFourCentimetersWhileHeldStartsRestoring() {
        var machine = heldMachine()
        let offset = WorldFrameDeviation(positionMeters: 0.04, yawDegrees: 0)
        XCTAssertEqual(machine.handle(reading(offset), at: 1), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testAYawOfSixTenthsOfADegreeWhileHeldStartsRestoring() {
        var machine = heldMachine()
        let turned = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0.6)
        XCTAssertEqual(machine.handle(reading(turned), at: 1), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testAYawOfFourTenthsOfADegreeWhileHeldIsLeftAlone() {
        var machine = heldMachine()
        let turned = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0.4)
        XCTAssertEqual(machine.handle(reading(turned), at: 1), .none)
        XCTAssertEqual(machine.state, .held)
    }

    func testAfterATriggerTheOffsetIsCorrectedDownToTheStableTolerance() {
        var machine = heldMachine()
        _ = machine.handle(reading(WorldFrameDeviation(positionMeters: 0.04, yawDegrees: 0)), at: 1)
        // Back below the trigger is not enough while restoring.
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: 1.5), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testRepeatedCorrectionsLoseTheFrame() {
        var machine = restoringMachine(at: 10)
        var time = 10.0
        for _ in 0..<WorldFrameConstants.maximumCorrectionsInWindow {
            time += WorldFrameConstants.secondsBetweenCorrections + 0.05
            XCTAssertEqual(machine.handle(reading(eightMillimeters), at: time), .correctOrigin)
            XCTAssertEqual(machine.state, .restoring)
        }
        time += WorldFrameConstants.secondsBetweenCorrections + 0.05
        XCTAssertLessThan(time - 10, WorldFrameConstants.correctionWindowSeconds)
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: time), .none)
        XCTAssertEqual(machine.state, .lost)
    }

    func testCorrectionsSpreadOverALongTimeDoNotLoseTheFrame() {
        var machine = heldMachine()
        let offset = WorldFrameDeviation(positionMeters: 0.04, yawDegrees: 0)
        for round in 0..<(WorldFrameConstants.maximumCorrectionsInWindow * 2) {
            let start = Double(round) * 60
            XCTAssertEqual(machine.handle(reading(offset), at: start), .correctOrigin)
            for index in 0..<WorldFrameConstants.requiredStableReadings {
                _ = machine.handle(reading(onOrigin), at: start + 0.3 + Double(index) * 0.02)
            }
            XCTAssertEqual(machine.state, .held)
        }
    }

    func testRestoringRecoversAfterEnoughStableReadings() {
        var machine = restoringMachine(at: 10)
        for index in 0..<(WorldFrameConstants.requiredStableReadings - 1) {
            XCTAssertEqual(machine.handle(reading(onOrigin), at: 10 + Double(index) * 0.02), .none)
            XCTAssertEqual(machine.state, .restoring)
        }
        XCTAssertEqual(machine.handle(reading(onOrigin), at: 10.5), .none)
        XCTAssertEqual(machine.state, .held)
    }

    func testADeviationWhileRestoringAsksForACorrectionAndStartsCountingAgain() {
        var machine = restoringMachine(at: 10)
        for index in 0..<5 {
            _ = machine.handle(reading(onOrigin), at: 10 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.handle(reading(moved), at: 10.2), .correctOrigin)
        for index in 0..<(WorldFrameConstants.requiredStableReadings - 1) {
            _ = machine.handle(reading(onOrigin), at: 10.6 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .restoring)
        _ = machine.handle(reading(onOrigin), at: 11.2)
        XCTAssertEqual(machine.state, .held)
    }

    func testCorrectionsAreNotRepeatedBeforeARKitAppliedTheLastOne() {
        var machine = restoringMachine(at: 10)
        XCTAssertEqual(machine.handle(reading(moved), at: 10.10), .correctOrigin)
        XCTAssertEqual(machine.handle(reading(moved), at: 10.12), .none)
        XCTAssertEqual(machine.handle(reading(moved), at: 10.10 + WorldFrameConstants.secondsBetweenCorrections + 0.01), .correctOrigin)
    }

    func testACameraJumpWithTheMarkerInPlaceLeavesTheFrameUnverified() {
        // The origin moved but the marker was not carried along: the marker cannot be trusted.
        // The frame is not given up for that: the check against the room decides.
        var machine = restoringMachine(at: 10)
        for index in 0..<5 {
            _ = machine.handle(reading(onOrigin), at: 10 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.handle(reading(onOrigin, cameraJumped: true), at: 10.2), .none)
        XCTAssertEqual(machine.state, .restoring)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(reading(onOrigin), at: 10.3 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .unverified)
    }

    func testACameraJumpTogetherWithAMovedMarkerIsCorrected() {
        // The normal case right after a configuration change: both moved, and the marker says by how much.
        var machine = restoringMachine(at: 10)
        XCTAssertEqual(machine.handle(reading(moved, cameraJumped: true), at: 10.1), .correctOrigin)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testRestoringTimesOut() {
        var machine = machineAfterConfigurationChange(at: 10)
        XCTAssertEqual(machine.handle(.timePassed, at: 10 + WorldFrameConstants.restoreTimeLimitSeconds - 0.1), .none)
        XCTAssertEqual(machine.state, .restoring)
        XCTAssertEqual(machine.handle(.timePassed, at: 10 + WorldFrameConstants.restoreTimeLimitSeconds + 0.1), .none)
        XCTAssertEqual(machine.state, .lost)
    }

    func testAReadingAfterTheTimeLimitDoesNotRescueTheFrame() {
        var machine = machineAfterConfigurationChange(at: 10)
        _ = machine.handle(reading(onOrigin), at: 10 + WorldFrameConstants.restoreTimeLimitSeconds + 1)
        XCTAssertEqual(machine.state, .lost)
    }

    func testAnInterruptionWhileHeldBlocksUntilTheFrameIsVerifiedAgain() {
        var machine = heldMachine()
        XCTAssertEqual(machine.handle(.interrupted, at: 5), .none)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testTheTimeLimitStartsWhenTheAppComesBack() {
        var machine = heldMachine()
        _ = machine.handle(.interrupted, at: 5)
        // An hour in the background does not count against the limit.
        _ = machine.handle(.resumed, at: 3605)
        XCTAssertEqual(machine.state, .restoring)
        _ = machine.handle(.timePassed, at: 3605 + WorldFrameConstants.restoreTimeLimitSeconds - 0.1)
        XCTAssertEqual(machine.state, .restoring)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(reading(onOrigin), at: 3606 + Double(index) * 0.02)
        }
        // The marker is on the origin, but it cannot say whether both are still where they were
        // in the room. See WorldFrameVerificationTests.
        XCTAssertEqual(machine.state, .unverified)
    }

    func testTimeDoesNotRunOutWhileInterrupted() {
        var machine = heldMachine()
        _ = machine.handle(.interrupted, at: 5)
        _ = machine.handle(.timePassed, at: 500)
        XCTAssertEqual(machine.state, .restoring)
    }

    func testRunningTheConfigurationAfterThePauseReadsTheMarkerAgainAndLeavesTheFrameUnverified() {
        // Pausing the camera counts as an interruption. Continuing later runs the configuration.
        var machine = heldMachine()
        _ = machine.handle(.interrupted, at: 5)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 600)
        XCTAssertEqual(machine.state, .restoring)
        // The first reading is the correction that follows every configuration change.
        XCTAssertEqual(machine.handle(reading(eightMillimeters), at: 600.05), .correctOrigin)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(reading(onOrigin), at: 600.4 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .unverified)
    }

    func testTheTimeLimitRunsAgainAfterTheConfigurationWasRunAfterAPause() {
        var machine = heldMachine()
        _ = machine.handle(.interrupted, at: 5)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 600)
        _ = machine.handle(.timePassed, at: 600 + WorldFrameConstants.restoreTimeLimitSeconds + 0.1)
        XCTAssertEqual(machine.state, .lost)
    }

    func testLostStaysLostUntilTheConfigurationIsRunAgain() {
        var machine = heldMachine()
        _ = machine.handle(.configurationChanged(hasMarker: false), at: 1)
        _ = machine.handle(reading(onOrigin), at: 2)
        _ = machine.handle(.interrupted, at: 3)
        _ = machine.handle(.resumed, at: 4)
        XCTAssertEqual(machine.state, .lost)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 5)
        XCTAssertEqual(machine.state, .restoring)
    }

    // MARK: - Placement

    func testPlacementNeedsAHeldFrameARunningSessionAndUsableTracking() {
        XCTAssertTrue(PlacementPolicy.isAllowed(tracking: .normal, frameState: .held, isSessionRunning: true, isBlocked: false))
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: .held, isSessionRunning: false, isBlocked: false))
        XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: .held, isSessionRunning: true, isBlocked: true))
        for state in [WorldFrameState.notEstablished, .restoring, .lost] {
            XCTAssertFalse(PlacementPolicy.isAllowed(tracking: .normal, frameState: state, isSessionRunning: true, isBlocked: false))
        }
    }

    func testPlacementByTrackingCondition() {
        let allowed: [TrackingCondition: Bool] = [
            .normal: true,
            .insufficientFeatures: true,
            .excessiveMotion: false,
            .initializing: false,
            .relocalizing: false,
            .limitedForUnknownReason: false,
            .notAvailable: false,
            .noFrame: false,
        ]
        XCTAssertEqual(allowed.count, TrackingCondition.allCases.count)
        for (condition, expected) in allowed {
            XCTAssertEqual(
                PlacementPolicy.isAllowed(tracking: condition, frameState: .held, isSessionRunning: true, isBlocked: false),
                expected,
                "\(condition)"
            )
        }
    }

    func testTrackingMessages() {
        XCTAssertNil(TrackingCondition.normal.userMessage)
        XCTAssertNil(TrackingCondition.noFrame.userMessage)
        // Placing is allowed in this state, so the text must not tell the user that it is not.
        XCTAssertEqual(
            TrackingCondition.insufficientFeatures.userMessage,
            "Tracking is limited. Positions placed now are recorded as limited quality."
        )
        for condition in [TrackingCondition.excessiveMotion, .initializing, .relocalizing, .limitedForUnknownReason, .notAvailable] {
            XCTAssertEqual(condition.userMessage, PlacementError.trackingTooPoor.errorDescription, "\(condition)")
        }
    }

    func testPlacementCanIgnoreTheBlockForTheAlignmentCheckOnly() {
        // The alignment check and the HVAC pipeline must be able to raycast while placing is
        // still locked, for example during a capture.
        XCTAssertTrue(PlacementPolicy.isSamplingAllowed(tracking: .normal, frameState: .held, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isSamplingAllowed(tracking: .relocalizing, frameState: .held, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isSamplingAllowed(tracking: .normal, frameState: .restoring, isSessionRunning: true))
        XCTAssertFalse(PlacementPolicy.isSamplingAllowed(tracking: .normal, frameState: .held, isSessionRunning: false))
    }

    func testTrackingQualityForProvenance() {
        XCTAssertEqual(TrackingCondition.normal.quality, .normal)
        XCTAssertEqual(TrackingCondition.insufficientFeatures.quality, .limited)
        XCTAssertEqual(TrackingCondition.excessiveMotion.quality, .limited)
        XCTAssertEqual(TrackingCondition.relocalizing.quality, .limited)
        XCTAssertEqual(TrackingCondition.initializing.quality, .limited)
        XCTAssertEqual(TrackingCondition.limitedForUnknownReason.quality, .limited)
        XCTAssertEqual(TrackingCondition.notAvailable.quality, .notAvailable)
        XCTAssertEqual(TrackingCondition.noFrame.quality, .unknown)
    }

    func testTheMarkerIsOnlyReadWhileTrackingIsNormal() {
        XCTAssertTrue(TrackingCondition.normal.allowsReadingAnchors)
        for condition in TrackingCondition.allCases where condition != .normal {
            XCTAssertFalse(condition.allowsReadingAnchors, "\(condition)")
        }
    }
}
