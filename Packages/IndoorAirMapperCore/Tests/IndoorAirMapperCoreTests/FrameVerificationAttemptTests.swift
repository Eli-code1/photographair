import XCTest
import simd
@testable import IndoorAirMapperCore

/// One attempt to confirm the position. Samples from before a change of the frame say nothing
/// about the frame after it, so a change during the attempt starts it over.
final class FrameVerificationAttemptTests: XCTestCase {
    private func stamp(disturbance: Int = 0, scan: Int = 1, epoch: Int = 3) -> FrameStamp {
        FrameStamp(scanGeneration: scan, verificationEpoch: epoch, disturbance: disturbance)
    }

    private func batch(_ count: Int, x: Float = 0) -> DepthSampleBatch {
        DepthSampleBatch(status: .sampled, samples: (0..<count).map {
            ScanAlignmentSample(position: SIMD3(x, 1, Float($0)), normal: SIMD3(1, 0, 0))
        })
    }

    private func result(_ verdict: ScanAlignmentVerdict) -> ScanAlignmentResult {
        ScanAlignmentResult(sampleCount: 40, agreeingCount: 30, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: verdict)
    }

    func testSamplesOfOneFrameAddUp() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        attempt.add(batch(20), at: 100, stamp: stamp())
        attempt.add(batch(30), at: 100.5, stamp: stamp())
        XCTAssertEqual(attempt.samples.count, 50)
        XCTAssertEqual(attempt.framesWithDepth, 2)
        XCTAssertEqual(attempt.restarts, 0)
    }

    func testAChangeOfTheFrameThrowsTheSamplesAwayAndStartsOver() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        attempt.add(batch(20, x: 1), at: 100, stamp: stamp())
        attempt.add(batch(20, x: 1), at: 100.5, stamp: stamp())

        // The camera pose broke, or the origin was put back, or the iPad lost its place.
        attempt.add(batch(15, x: 2), at: 101, stamp: stamp(disturbance: 1))

        XCTAssertEqual(attempt.samples.count, 15)
        XCTAssertTrue(attempt.samples.allSatisfy { $0.position.x == 2 }, "only samples from after the change are left")
        XCTAssertEqual(attempt.restarts, 1)
        XCTAssertEqual(attempt.framesWithDepth, 1)
    }

    func testAnotherScanOrAnotherVerificationStartsOverToo() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        attempt.add(batch(20), at: 100, stamp: stamp())
        attempt.add(batch(5), at: 100.5, stamp: stamp(scan: 2))
        XCTAssertEqual(attempt.samples.count, 5)
        attempt.add(batch(7), at: 101, stamp: stamp(scan: 2, epoch: 4))
        XCTAssertEqual(attempt.samples.count, 7)
        XCTAssertEqual(attempt.restarts, 2)
    }

    func testTheTimeStartsOverWithTheAttempt() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        attempt.add(batch(20), at: 100, stamp: stamp())
        attempt.add(batch(20), at: 109, stamp: stamp(disturbance: 1))
        // Ten seconds after the first start, but one second after the change: no failure yet.
        XCTAssertNil(attempt.outcome(of: result(.suspect), at: 110))
        // And an aligned result needs its minimum time after the change too.
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 110))
        XCTAssertEqual(attempt.outcome(of: result(.aligned), at: 109 + FrameVerificationRules.minimumSeconds), .passed)
        XCTAssertEqual(attempt.outcome(of: result(.suspect), at: 109 + FrameVerificationRules.timeLimitSeconds), .failed)
    }

    func testAnUndisturbedAttemptPassesAndFailsAsBefore() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        attempt.add(batch(20), at: 100, stamp: stamp())
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 100.5))
        XCTAssertEqual(attempt.outcome(of: result(.aligned), at: 102), .passed)
        XCTAssertNil(attempt.outcome(of: result(.insufficientData), at: 105))
        XCTAssertEqual(attempt.outcome(of: result(.insufficientData), at: 110), .failed)
    }

    func testAnAttemptThatKeepsBeingDisturbedIsBrokenOffAndDoesNotCount() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        var time = 100.0
        var disturbance = 0
        var outcome: FrameVerificationOutcome?
        while outcome == nil, time < 200 {
            time += 3
            disturbance += 1
            attempt.add(batch(10), at: time, stamp: stamp(disturbance: disturbance))
            outcome = attempt.outcome(of: result(.suspect), at: time + 0.5)
        }
        XCTAssertEqual(outcome, .brokenOff)
        XCTAssertLessThanOrEqual(time, 100 + FrameVerificationRules.longestAttemptSeconds + 3)
        XCTAssertFalse(FrameVerificationOutcome.brokenOff.countsAsAttempt)
    }

    func testWithoutDepthTheAttemptCouldNotRun() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        attempt.add(DepthSampleBatch(status: .noDepth, samples: []), at: 100, stamp: stamp())
        attempt.add(DepthSampleBatch(status: .notAllowed, samples: []), at: 105, stamp: stamp())
        XCTAssertEqual(attempt.framesWithDepth, 0)
        XCTAssertEqual(attempt.outcome(of: result(.insufficientData), at: 110), .couldNotRun)
    }

    func testTheSamplesAreLimited() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp())
        for index in 0..<20 {
            attempt.add(batch(108), at: 100 + Double(index) * 0.5, stamp: stamp())
        }
        XCTAssertEqual(attempt.samples.count, FrameVerificationRules.maximumSampleCount)
    }

    func testTheLongestAttempt() {
        XCTAssertEqual(FrameVerificationRules.longestAttemptSeconds, 30)
    }

    // MARK: - What counts as a change of the frame

    private let onOrigin = WorldFrameDeviation(positionMeters: 0, yawDegrees: 0)

    private func unverifiedMachine() -> WorldFrameStateMachine {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        _ = machine.handle(.trackingObserved(.relocalizing), at: 21)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: onOrigin, cameraJumped: false), at: 22 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .unverified)
        return machine
    }

    func testQuietReadingsAreNoChange() {
        var machine = unverifiedMachine()
        let before = machine.disturbances
        _ = machine.handle(.markerRead(deviation: onOrigin, cameraJumped: false), at: 30)
        _ = machine.handle(.trackingObserved(.normal), at: 30.1)
        _ = machine.handle(.timePassed, at: 30.2)
        XCTAssertEqual(machine.disturbances, before)
    }

    func testAJumpOfTheCameraIsAChange() {
        var machine = unverifiedMachine()
        let before = machine.disturbances
        _ = machine.handle(.markerRead(deviation: onOrigin, cameraJumped: true), at: 30)
        XCTAssertEqual(machine.disturbances, before + 1)
        XCTAssertEqual(machine.state, .unverified)
    }

    func testPuttingTheOriginBackIsAChange() {
        var machine = unverifiedMachine()
        let before = machine.disturbances
        let farOff = WorldFrameDeviation(positionMeters: 0.2, yawDegrees: 0)
        XCTAssertEqual(machine.handle(.markerRead(deviation: farOff, cameraJumped: false), at: 30), .correctOrigin)
        XCTAssertEqual(machine.disturbances, before + 1)
    }

    func testLosingThePlaceIsAChange() {
        var machine = unverifiedMachine()
        let before = machine.disturbances
        _ = machine.handle(.trackingObserved(.relocalizing), at: 30)
        XCTAssertGreaterThan(machine.disturbances, before)
    }

    func testAnInterruptionAndARunAreChanges() {
        var machine = unverifiedMachine()
        var before = machine.disturbances
        _ = machine.handle(.interrupted, at: 30)
        XCTAssertGreaterThan(machine.disturbances, before)
        before = machine.disturbances
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 40)
        XCTAssertGreaterThan(machine.disturbances, before)
    }

    func testLookingAtAPlainWallForLongIsOneChangeNotOneForEveryReading() {
        // The user is asked to look at the walls. A plain wall shows little detail, which is
        // reported for as long as it is in view. If every reading counted, no attempt would
        // ever come to an end.
        var machine = unverifiedMachine()
        _ = machine.handle(.trackingObserved(.normal), at: 30)
        let before = machine.disturbances
        var time = 30.0
        while time < 36 {
            time += 0.1
            _ = machine.handle(.trackingObserved(.insufficientFeatures), at: time)
        }
        XCTAssertEqual(machine.disturbances, before + 1)
        _ = machine.handle(.trackingObserved(.normal), at: 36.1)
        while time < 40 {
            time += 0.1
            _ = machine.handle(.trackingObserved(.insufficientFeatures), at: time)
        }
        XCTAssertEqual(machine.disturbances, before + 2)
    }

    func testAPassedCheckAfterAChangeDuringItDoesNotHold() {
        // The check reports with the stamp it measured under. A result for a frame that has
        // changed since is not taken.
        var machine = unverifiedMachine()
        let measuredUnder = machine.disturbances
        _ = machine.handle(.markerRead(deviation: onOrigin, cameraJumped: true), at: 30)
        _ = machine.handle(.physicalVerification(passed: true, disturbance: measuredUnder), at: 30.1)
        XCTAssertEqual(machine.state, .unverified)
        XCTAssertEqual(machine.failedVerifications, 0)

        _ = machine.handle(.physicalVerification(passed: true, disturbance: machine.disturbances), at: 35)
        XCTAssertEqual(machine.state, .held)
    }
}

/// Putting the frame back during an attempt.
extension FrameVerificationAttemptTests {
    private func suspect() -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 1, ignoredSampleCount: 0, medianDistanceMeters: 0.23,
            verdict: .suspect, floorSampleCount: 295, floorOffsetMeters: 0.004, reason: .wallsDoNotMatch
        )
    }

    private var stampNow: FrameStamp { FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0) }

    func testACorrectionIsTriedOnceTheSamplesSayTheFrameIsOff() {
        let attempt = FrameVerificationAttempt(at: 100, stamp: stampNow)
        let after = FrameVerificationRules.correctionAfterSeconds
        XCTAssertFalse(attempt.shouldTryCorrection(for: suspect(), at: 100 + after - 0.1))
        XCTAssertTrue(attempt.shouldTryCorrection(for: suspect(), at: 100 + after))
    }

    func testNoCorrectionIsTriedWhileTheCheckMayStillPassOrHasTooLittle() {
        let attempt = FrameVerificationAttempt(at: 100, stamp: stampNow)
        var aligned = suspect()
        aligned.verdict = .aligned
        XCTAssertFalse(attempt.shouldTryCorrection(for: aligned, at: 105))
        var little = suspect()
        little.verdict = .insufficientData
        // Too little was seen. Looking around more is what helps, until the time is up.
        XCTAssertFalse(attempt.shouldTryCorrection(for: little, at: 105))
        XCTAssertTrue(attempt.shouldTryCorrection(for: little, at: 100 + FrameVerificationRules.timeLimitSeconds))
    }

    func testAfterTwoCorrectionsNoFurtherOneIsTried() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stampNow)
        attempt.correctionWasApplied(at: 104)
        XCTAssertEqual(attempt.corrections, 1)
        XCTAssertFalse(attempt.shouldTryCorrection(for: suspect(), at: 104.5), "fresh samples first")
        XCTAssertTrue(attempt.shouldTryCorrection(for: suspect(), at: 104 + FrameVerificationRules.correctionAfterSeconds))
        attempt.correctionWasApplied(at: 108)
        XCTAssertFalse(attempt.shouldTryCorrection(for: suspect(), at: 120))
        XCTAssertEqual(FrameVerificationRules.maximumCorrectionsPerAttempt, 2)
    }

    func testACorrectionThrowsTheSamplesAwayAndStartsTheClock() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stampNow)
        attempt.add(DepthSampleBatch(status: .sampled, samples: [ScanAlignmentSample(position: .zero, normal: SIMD3(1, 0, 0))]), at: 100, stamp: stampNow)
        attempt.correctionWasApplied(at: 104)
        XCTAssertEqual(attempt.samples.count, 0)
        XCTAssertEqual(attempt.framesWithDepth, 0)
        attempt.add(DepthSampleBatch(status: .sampled, samples: []), at: 104.5, stamp: stampNow)
        // The check that follows a correction has its full time, and must pass with its own samples.
        XCTAssertNil(attempt.outcome(of: suspect(), at: 104 + FrameVerificationRules.timeLimitSeconds - 0.1))
        XCTAssertEqual(attempt.outcome(of: suspect(), at: 104 + FrameVerificationRules.timeLimitSeconds), .failed)
    }

    func testPuttingTheFrameBackDoesNotVerifyIt() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        _ = machine.handle(.configurationChanged(hasMarker: true), at: 20)
        _ = machine.handle(.trackingObserved(.relocalizing), at: 21)
        for index in 0..<WorldFrameConstants.requiredStableReadings {
            _ = machine.handle(.markerRead(deviation: WorldFrameDeviation(positionMeters: 0, yawDegrees: 0), cameraJumped: false), at: 22 + Double(index) * 0.02)
        }
        XCTAssertEqual(machine.state, .unverified)
        let before = machine.disturbances

        _ = machine.handle(.framePutBack, at: 30)

        XCTAssertEqual(machine.state, .unverified, "only a check that passes afterwards verifies the frame")
        XCTAssertEqual(machine.disturbances, before + 1, "samples from before the correction are not used")
        XCTAssertEqual(machine.failedVerifications, 0)
        // The marker is set anew and is missing for a moment. That is no reason to give up.
        _ = machine.handle(.markerMissing, at: 30.1)
        XCTAssertEqual(machine.state, .unverified)
    }

    func testPuttingTheFrameBackIsOnlyForAnUnverifiedFrame() {
        var machine = WorldFrameStateMachine()
        _ = machine.handle(.roomBegan, at: 0)
        let before = machine.disturbances
        _ = machine.handle(.framePutBack, at: 5)
        XCTAssertEqual(machine.state, .held)
        XCTAssertEqual(machine.disturbances, before)
    }

    func testTheOneTextWhileTheAppLooksForItsPlace() {
        XCTAssertEqual(
            WorldFrameTexts.verifyingMessage,
            "Finding the iPad's place in the room. Look around slowly at the walls and the floor."
        )
    }
}
