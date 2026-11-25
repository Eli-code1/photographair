import XCTest
import simd
@testable import IndoorAirMapperCore

/// What follows a correction of the frame. The correction is a proposal. It is checked with
/// evidence that the estimate did not have: a stricter rule, and views of the room that the
/// camera had not seen when the estimate was made. When that check does not pass in its time,
/// the correction is taken back.
///
/// Found by review: the check after a correction looked at the same walls that had just been
/// fitted onto the room model, under a looser rule than the fit. It confirmed whatever the
/// estimate had come to.
final class FrameCorrectionCheckTests: XCTestCase {
    private let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0)
    private let after = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 1)
    private let up = SIMD3<Float>(0, 1, 0)

    private func looking(degrees: Float, down: Float = 0) -> SIMD3<Float> {
        let flat = SIMD3<Float>(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180))
        return simd_normalize(flat * cos(down * .pi / 180) - up * sin(down * .pi / 180))
    }

    private func batch(lookingDegrees: Float?, down: Float = 0, count: Int = 50) -> DepthSampleBatch {
        DepthSampleBatch(
            status: .sampled,
            samples: (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0)) },
            cameraForward: lookingDegrees.map { looking(degrees: $0, down: down) }
        )
    }

    private func result(_ verdict: ScanAlignmentVerdict) -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 400, agreeingCount: verdict == .aligned ? 380 : 1, ignoredSampleCount: 0, medianDistanceMeters: 0.23,
            verdict: verdict, floorSampleCount: 295, floorOffsetMeters: 0.004, reason: verdict == .aligned ? nil : .wallsDoNotMatch
        )
    }

    private func correction(yawDegrees: Float = 0, shift: SIMD3<Float> = SIMD3(-0.23, 0, 0)) -> FrameCorrection {
        var transform = simd_float4x4(simd_quatf(angle: yawDegrees * .pi / 180, axis: up))
        transform.columns.3 = SIMD4(shift, 1)
        return FrameCorrection(
            transform: transform, yawDegrees: yawDegrees, shift: shift,
            matchedWallSamples: 412, residualMeters: 0.012, shareWithinResidualLimit: 0.93
        )
    }

    /// An attempt that saw the room while looking at 0 and at 20 degrees, and was corrected.
    private func correctedAttempt() -> FrameVerificationAttempt {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0), at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 20), at: 102, stamp: stamp)
        attempt.correctionWasApplied(correction(), at: 104)
        return attempt
    }

    // MARK: - When a correction is tried

    func testACorrectionIsTriedOnceTheSamplesSayTheFrameIsOff() {
        let attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        let wait = FrameVerificationRules.correctionAfterSeconds
        XCTAssertFalse(attempt.shouldTryCorrection(for: result(.suspect), at: 100 + wait - 0.1, isEnabled: true))
        XCTAssertTrue(attempt.shouldTryCorrection(for: result(.suspect), at: 100 + wait, isEnabled: true))
        XCTAssertFalse(attempt.shouldTryCorrection(for: result(.aligned), at: 105, isEnabled: true))
        XCTAssertFalse(attempt.shouldTryCorrection(for: result(.insufficientData), at: 105, isEnabled: true))
        XCTAssertTrue(attempt.shouldTryCorrection(for: result(.insufficientData), at: 100 + FrameVerificationRules.timeLimitSeconds, isEnabled: true))
    }

    func testOneCorrectionPerAttempt() {
        let attempt = correctedAttempt()
        XCTAssertFalse(attempt.shouldTryCorrection(for: result(.suspect), at: 130, isEnabled: true))
        XCTAssertEqual(FrameVerificationRules.maximumCorrectionsPerAttempt, 1)
    }

    // MARK: - The check after a correction

    func testTheSamplesFromBeforeAreThrownAway() {
        let attempt = correctedAttempt()
        XCTAssertEqual(attempt.samples.count, 0)
        XCTAssertNotNil(attempt.pendingCorrection)
        XCTAssertEqual(attempt.corrections, 1)
    }

    func testTheSameViewIsNoNewEvidence() {
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 0), at: 104.5, stamp: after)
        attempt.add(batch(lookingDegrees: 20), at: 105, stamp: after)
        attempt.add(batch(lookingDegrees: 45), at: 105.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 0, "45 degrees is 25 away from the view at 20")
        XCTAssertEqual(attempt.request(for: result(.insufficientData)), .toLookAround)
    }

    func testAViewThatIsTurnedBy30DegreesCounts() {
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 50), at: 105, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50)
        attempt.add(batch(lookingDegrees: -30), at: 105.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 100)
        attempt.add(batch(lookingDegrees: 180), at: 106, stamp: after)
        XCTAssertEqual(attempt.samples.count, 150)
        XCTAssertEqual(FrameVerificationRules.turnBeforeCheckingACorrectionDegrees, 30)
    }

    func testLookingDownDoesNotChangeWhichWayTheCameraLooks() {
        // The floor in front of the same wall is the same view.
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 10, down: 50), at: 105, stamp: after)
        XCTAssertEqual(attempt.samples.count, 0)
        attempt.add(batch(lookingDegrees: 90, down: 50), at: 105.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50)
    }

    func testAViewWithoutADirectionIsNoNewEvidence() {
        var attempt = correctedAttempt()
        // Straight down, or the direction is not known.
        attempt.add(batch(lookingDegrees: 90, down: 89), at: 105, stamp: after)
        attempt.add(batch(lookingDegrees: nil), at: 105.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 0)
    }

    func testTheViewsOfTheEstimateAreTurnedWithTheCorrection() {
        // The correction turned the frame by 20 degrees. A wall that was seen at 0 degrees is
        // seen at another angle now, although the camera did not move.
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0), at: 100, stamp: stamp)
        let turn = correction(yawDegrees: 20, shift: .zero)
        attempt.correctionWasApplied(turn, at: 104)
        let sameViewNow = turn.transform * SIMD4<Float>(looking(degrees: 0), 0)
        let batchNow = DepthSampleBatch(
            status: .sampled,
            samples: [ScanAlignmentSample(position: .zero, normal: SIMD3(1, 0, 0))],
            cameraForward: SIMD3(sameViewNow.x, sameViewNow.y, sameViewNow.z)
        )
        attempt.add(batchNow, at: 105, stamp: after)
        XCTAssertEqual(attempt.samples.count, 0)
    }

    func testBeforeACorrectionEveryViewCounts() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0), at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0), at: 100.5, stamp: stamp)
        attempt.add(batch(lookingDegrees: nil), at: 101, stamp: stamp)
        XCTAssertEqual(attempt.samples.count, 150)
        XCTAssertNil(attempt.request(for: result(.aligned)))
    }

    func testTheCheckAfterACorrectionUsesTheStrictRuleOfTheEstimate() {
        let base = ScanAlignmentRule(toleranceMeters: 0.10, minimumShare: 0.28, largestMedianMeters: 0.4)
        XCTAssertEqual(FrameVerificationAttempt(at: 100, stamp: stamp).rule(basedOn: base), base)
        let strict = correctedAttempt().rule(basedOn: base)
        XCTAssertEqual(strict, .afterACorrection)
        XCTAssertEqual(strict.toleranceMeters, Double(FrameCorrectionConstants.residualLimitMeters), accuracy: 1e-6)
        XCTAssertEqual(strict.minimumShare, Double(FrameCorrectionConstants.minimumShareWithinResidual), accuracy: 1e-6)
        XCTAssertEqual(strict.largestMedianMeters, Double(FrameCorrectionConstants.residualLimitMeters), accuracy: 1e-6)
    }

    // MARK: - How it ends

    func testACheckThatPassesWithNewEvidenceKeepsTheCorrection() {
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 60), at: 105, stamp: after)
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 105.2), "not before its minimum time")
        XCTAssertEqual(attempt.outcome(of: result(.aligned), at: 107), .passed)
    }

    func testAnAlignedResultWithoutNewEvidenceDoesNotPass() {
        // Nothing was accepted, so there is nothing the result could rest on.
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 5), at: 105, stamp: after)
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 107))
    }

    func testACorrectionThatIsNotConfirmedInItsTimeIsTakenBack() {
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 60), at: 105, stamp: after)
        // The time of the check runs from the correction, at 104.
        let limit = FrameVerificationRules.timeLimitSeconds
        XCTAssertNil(attempt.outcome(of: result(.suspect), at: 104 + limit - 0.1))
        XCTAssertEqual(attempt.outcome(of: result(.suspect), at: 104 + limit), .correctionTakenBack)
        XCTAssertTrue(FrameVerificationOutcome.correctionTakenBack.countsAsAttempt)
        XCTAssertTrue(FrameVerificationOutcome.correctionTakenBack.undoesTheCorrection)
        XCTAssertFalse(FrameVerificationOutcome.failed.undoesTheCorrection)
        XCTAssertFalse(FrameVerificationOutcome.passed.undoesTheCorrection)
    }

    func testACorrectionIsTakenBackWhenTheUserNeverTurned() {
        var attempt = correctedAttempt()
        var time = 104.5
        var outcome: FrameVerificationOutcome?
        while outcome == nil, time < 140 {
            attempt.add(batch(lookingDegrees: 10), at: time, stamp: after)
            outcome = attempt.outcome(of: result(.insufficientData), at: time)
            time += 0.5
        }
        XCTAssertEqual(outcome, .correctionTakenBack)
        XCTAssertLessThanOrEqual(time, 104.5 + FrameVerificationRules.timeLimitSeconds + 1)
    }

    func testACorrectionIsTakenBackWhenTheAttemptIsBrokenOff() {
        // The app goes to the background during the check of a correction. The correction was
        // never confirmed, so it must not stay.
        XCTAssertTrue(correctedAttempt().mustUndoCorrection(whenEndingWith: .brokenOff))
        XCTAssertTrue(correctedAttempt().mustUndoCorrection(whenEndingWith: .couldNotRun))
        XCTAssertTrue(correctedAttempt().mustUndoCorrection(whenEndingWith: .correctionTakenBack))
        XCTAssertFalse(correctedAttempt().mustUndoCorrection(whenEndingWith: .passed))
        XCTAssertFalse(FrameVerificationAttempt(at: 100, stamp: stamp).mustUndoCorrection(whenEndingWith: .failed))
    }

    func testAChangeOfTheFrameDuringTheCheckOfACorrectionKeepsTheCorrectionPending() {
        var attempt = correctedAttempt()
        attempt.add(batch(lookingDegrees: 60), at: 105, stamp: after)
        let again = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 2)
        attempt.add(batch(lookingDegrees: 70), at: 106, stamp: again)
        XCTAssertEqual(attempt.samples.count, 50, "the samples from before the change are gone")
        XCTAssertNotNil(attempt.pendingCorrection)
        XCTAssertEqual(attempt.rule(basedOn: .ofToday), .afterACorrection)
    }

    // MARK: - The text

    func testTheTextAsksToLookAroundUntilThereIsNewEvidence() {
        var attempt = correctedAttempt()
        XCTAssertEqual(attempt.request(for: result(.insufficientData)), .toLookAround)
        XCTAssertEqual(
            WorldFrameTexts.verifyingMessage(asking: .toLookAround),
            "Look around slowly"
        )
        attempt.add(batch(lookingDegrees: 60), at: 105, stamp: after)
        var floor = result(.insufficientData)
        floor.reason = .tooFewFloorSamples
        XCTAssertEqual(attempt.request(for: floor), .forTheFloor)
    }

    func testWhatTheCheckAsksForByItsReason() {
        let attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        func request(_ reason: ScanAlignmentReason?) -> WorldFrameTexts.Request? {
            var found = result(reason == nil ? .aligned : .insufficientData)
            found.reason = reason
            return attempt.request(for: found)
        }
        XCTAssertEqual(request(.tooFewFloorSamples), .forTheFloor)
        XCTAssertEqual(request(.floorHeightDoesNotMatch), .forTheFloor)
        XCTAssertEqual(request(.tooFewWallDirections), .toLookAround)
        XCTAssertEqual(request(.tooFewWallSamples), .toLookAround)
        XCTAssertNil(request(.wallsDoNotMatch))
        XCTAssertNil(request(nil))
    }
}

/// The switch.
extension FrameCorrectionCheckTests {
    func testPuttingTheFrameBackIsSwitchedOff() {
        XCTAssertFalse(FrameCorrectionFeature.isOnByDefault)
        XCTAssertFalse(FrameCorrectionFeature.isEnabled(arguments: ["IndoorAirMapper"], isDebugBuild: true))
        XCTAssertFalse(FrameCorrectionFeature.isEnabled(arguments: ["IndoorAirMapper", "-deviceSelfTest", "reopenWalk"], isDebugBuild: true))
        XCTAssertTrue(FrameCorrectionFeature.isEnabled(arguments: ["IndoorAirMapper", "-deviceSelfTest", "reopenWalk", "-putFrameBack"], isDebugBuild: true))
    }

    /// Audit APP-5: a TestFlight build never reads the launch argument, so a developer launch can't switch on a correction
    /// that has never run on a device.
    func testAReleaseBuildIgnoresTheLaunchArgument() {
        XCTAssertFalse(FrameCorrectionFeature.isEnabled(arguments: ["IndoorAirMapper", "-putFrameBack"], isDebugBuild: false))
        XCTAssertEqual(FrameCorrectionFeature.isEnabled(arguments: ["IndoorAirMapper"], isDebugBuild: false), FrameCorrectionFeature.isOnByDefault)
    }

    func testWhileItIsOffNoCorrectionIsEverTried() {
        let attempt = FrameVerificationAttempt(at: 100, stamp: FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0))
        let suspect = ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 1, ignoredSampleCount: 0, medianDistanceMeters: 0.23,
            verdict: .suspect, floorSampleCount: 295, floorOffsetMeters: 0.004, reason: .wallsDoNotMatch
        )
        for time in stride(from: 100.0, through: 140.0, by: 0.5) {
            XCTAssertFalse(attempt.shouldTryCorrection(for: suspect, at: time, isEnabled: false))
        }
    }

    func testWhileItIsOffTheCheckEndsAsItDidBefore() {
        // The check says what it found: it fails after its time, and that counts as an attempt.
        let attempt = FrameVerificationAttempt(at: 100, stamp: FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0))
        var suspect = ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 1, ignoredSampleCount: 0, medianDistanceMeters: 0.23,
            verdict: .suspect, floorSampleCount: 295, floorOffsetMeters: 0.004, reason: .wallsDoNotMatch
        )
        // Build 78: walls of two directions, since less says nothing (`sawTooLittle`).
        suspect.wallDirectionCount = 2
        var started = attempt
        started.add(DepthSampleBatch(status: .sampled, samples: []), at: 100, stamp: FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0))
        XCTAssertNil(started.outcome(of: suspect, at: 105))
        XCTAssertEqual(started.outcome(of: suspect, at: 100 + FrameVerificationRules.timeLimitSeconds), .failed)
        XCTAssertNil(started.pendingCorrection)
    }
}
