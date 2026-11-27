import XCTest
import simd
@testable import IndoorAirMapperCore

/// The second review of task 114: five minor points, three of them about the recorder lines the next iPad visit reads.
final class FrameMarkerKeeperSecondReviewTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)

    private func turn(_ degrees: Float, shift: SIMD3<Float>) -> simd_float4x4 {
        var matrix = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: up))
        matrix.columns.3 = SIMD4(shift, 1)
        return matrix
    }

    private func correctionOfTheLog() -> FrameCorrection {
        let shift = SIMD3<Float>(0.080, -0.032, 0.071)
        return FrameCorrection(
            transform: turn(-0.94, shift: simd_normalize(shift) * 0.1101), yawDegrees: -0.94, shift: shift,
            matchedWallSamples: 195, residualMeters: 0.013, shareWithinResidualLimit: 0.9
        )
    }

    // MARK: - Minor 1: the put-back line names the nearer case and both distances

    func testThePutBackLineNamesTheNearerCaseWithBothDistances() throws {
        let keeper = try XCTUnwrap(FrameMarkerKeeper().applying(correctionOfTheLog(), markerReads: matrix_identity_float4x4)).keeper
        // ARKit drops the corrected origin and lines up 8 mm from where it was before the correction.
        let dropped = try XCTUnwrap(keeper.putBackRecordLine(markerReads: turn(0, shift: SIMD3(0.008, 0, 0))))
        XCTAssertTrue(dropped.contains("0.008 m"), dropped)
        XCTAssertTrue(dropped.contains("from where it was before the correction and 0.1"), dropped)
        XCTAssertTrue(dropped.contains("from where the correction put it"), dropped)
        XCTAssertTrue(dropped.hasSuffix("so ARKit dropped the corrected origin"), dropped)
        // The map drifts 4 cm from the corrected origin.
        let drifted = try XCTUnwrap(keeper.putBackRecordLine(markerReads: correctionOfTheLog().transform * turn(0, shift: SIMD3(0.04, 0, 0))))
        XCTAssertTrue(drifted.contains("and 0.040 m"), drifted)
        XCTAssertTrue(drifted.hasSuffix("so the map moved"), drifted)
        for line in [dropped, drifted] {
            XCTAssertFalse(line.contains("\u{2014}"))
            XCTAssertFalse(line.contains("saved map"), "a correction outside a come back has no saved map to go back to")
        }
    }

    // MARK: - Minor 2: the take-back and restart lines say the times

    private let first = FrameStamp(scanGeneration: 4, verificationEpoch: 5, disturbance: 1)

    private func stamp(_ disturbance: Int) -> FrameStamp {
        FrameStamp(scanGeneration: 4, verificationEpoch: 5, disturbance: disturbance)
    }

    private func batch(lookingDegrees: Float, count: Int = 40) -> DepthSampleBatch {
        DepthSampleBatch(
            status: .sampled,
            samples: (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0), source: .depth) },
            cameraForward: SIMD3<Float>(cos(lookingDegrees * .pi / 180), 0, sin(lookingDegrees * .pi / 180))
        )
    }

    private func result(_ verdict: ScanAlignmentVerdict) -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 300, agreeingCount: verdict == .aligned ? 280 : 1, ignoredSampleCount: 0, medianDistanceMeters: 0.02,
            verdict: verdict, floorSampleCount: 70, floorOffsetMeters: 0.01, reason: verdict == .aligned ? nil : .wallsDoNotMatch
        )
    }

    /// The build 99 check: corrected at 43.882, new views from 46.408, restarts at 48.931 and 50.447.
    private func replay() -> FrameVerificationAttempt {
        var attempt = FrameVerificationAttempt(at: 41.847, stamp: first)
        attempt.poseSteady(since: 41.85, at: 41.858)
        var time = 41.858
        while time < 43.88 {
            attempt.add(batch(lookingDegrees: Float(time - 41.858) * 10), at: time, stamp: first)
            time += 0.5
        }
        attempt.correctionWasApplied(correctionOfTheLog(), at: 43.882, stamp: stamp(2))
        attempt.poseSteady(since: 43.882, at: 43.9)
        time = 46.408
        while time < 48.8 {
            attempt.add(batch(lookingDegrees: 90), at: time, stamp: stamp(2))
            time += 0.5
        }
        return attempt
    }

    func testTheRestartLineSaysWhatTheConfirmationGotBack() {
        var attempt = replay()
        XCTAssertEqual(attempt.restartNote, "")
        attempt.add(batch(lookingDegrees: 95), at: 48.931, stamp: stamp(3))
        XCTAssertEqual(attempt.lastTimeGivenBack, 2.523, accuracy: 0.001)
        XCTAssertEqual(attempt.restartNote, ", the correction's check got 2.5 s back (2.5 s in all)")
        attempt.add(batch(lookingDegrees: 100), at: 50.447, stamp: stamp(4))
        XCTAssertEqual(attempt.timeGivenBack, 4.039, accuracy: 0.001)
        XCTAssertEqual(attempt.restartNote, ", the correction's check got 1.5 s back (4.0 s in all)")
        XCTAssertEqual(attempt.correctionAppliedAt, 43.882)
    }

    func testTheTakeBackLineSaysHowLongTheConfirmationRan() {
        XCTAssertEqual(
            ComeBackCorrection.takenBackLine(secondsSinceTheCorrection: 57.921 - 43.882, givenBack: 4.039),
            "come back correction taken back, not confirmed in 14.0 s since it was applied (4.0 s of that given back for restarts); "
                + "the check goes on as before, with its full time"
        )
        XCTAssertEqual(
            ComeBackCorrection.takenBackLine(secondsSinceTheCorrection: 10.02, givenBack: 0),
            "come back correction taken back, not confirmed in 10.0 s since it was applied; the check goes on as before, with its full time"
        )
    }

    // MARK: - Minor 4: 1.5 s of samples since the last restart before a pass

    func testAConfirmationNeedsOneAndAHalfSecondsSinceTheLastRestart() {
        var attempt = replay()
        attempt.add(batch(lookingDegrees: 95), at: 48.931, stamp: stamp(3))
        attempt.add(batch(lookingDegrees: 100), at: 50.447, stamp: stamp(4))
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 50.447), "not on the first batch after the restart")
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 50.447 + FrameVerificationRules.minimumSeconds - 0.01))
        XCTAssertEqual(attempt.outcome(of: result(.aligned), at: 50.447 + FrameVerificationRules.minimumSeconds + 0.001), .passed)
    }

    func testTheMinimumAfterACorrectionStillCountsFromTheCorrection() {
        var attempt = replay()
        XCTAssertNil(attempt.outcome(of: result(.aligned), at: 43.882 + FrameVerificationRules.minimumSeconds - 0.01))
        attempt.add(batch(lookingDegrees: 120), at: 48.6, stamp: stamp(2))
        XCTAssertEqual(attempt.outcome(of: result(.aligned), at: 48.7), .passed)
    }

    // MARK: - Minor 3 and 5: one rule for the frames after the app's own move

    func testOneRuleDecidesWhetherAFrameAfterTheAppsMoveIsUsed() {
        XCTAssertEqual(AppOriginMove.settleSeconds, 0.2)
        XCTAssertTrue(AppOriginMove.isSettled(frameTime: 10, originMovedAtFrameTime: nil))
        XCTAssertFalse(AppOriginMove.isSettled(frameTime: 10, originMovedAtFrameTime: 10), "never the frame of the move itself")
        XCTAssertFalse(AppOriginMove.isSettled(frameTime: 10.2, originMovedAtFrameTime: 10))
        XCTAssertTrue(AppOriginMove.isSettled(frameTime: 10.21, originMovedAtFrameTime: 10))
        // The keeper and the depth samples follow it.
        for time in [10.0, 10.1, 10.2, 10.21, 11] {
            XCTAssertEqual(FrameMarkerKeeper.isReadable(frameTime: time, originMovedAtFrameTime: 10),
                           AppOriginMove.isSettled(frameTime: time, originMovedAtFrameTime: 10))
            XCTAssertEqual(AppOriginMove.mayTakeDepthSamples(frameTime: time, originMovedAtFrameTime: 10),
                           AppOriginMove.isSettled(frameTime: time, originMovedAtFrameTime: 10))
        }
    }

    func testTheKeepersLookSkipsStaleFramesAndPoorTracking() {
        XCTAssertEqual(FrameMarkerKeeper.look(frameTime: 11, originMovedAtFrameTime: 10, trackingAllowsReading: true), .read)
        XCTAssertEqual(FrameMarkerKeeper.look(frameTime: 10.1, originMovedAtFrameTime: 10, trackingAllowsReading: true), .skip)
        XCTAssertEqual(FrameMarkerKeeper.look(frameTime: 11, originMovedAtFrameTime: 10, trackingAllowsReading: false), .skip)
        XCTAssertEqual(FrameMarkerKeeper.look(frameTime: 11, originMovedAtFrameTime: nil, trackingAllowsReading: true), .read)
        let marker = turn(1, shift: SIMD3(0.1, 0, 0))
        XCTAssertNil(FrameMarkerKeeper.reading(of: marker, frameTime: 10.1, originMovedAtFrameTime: 10, trackingAllowsReading: true))
        XCTAssertEqual(FrameMarkerKeeper.reading(of: marker, frameTime: 11, originMovedAtFrameTime: 10, trackingAllowsReading: true), marker)
    }
}
