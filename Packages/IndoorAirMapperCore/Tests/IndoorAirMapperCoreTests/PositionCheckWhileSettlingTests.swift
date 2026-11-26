import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 108 (the owner: "see why the camera took so long to load"): in the build 97 log the room was found 5.0 s after
/// placing opened, the pose then settled for 1.8 s with no sample taken, and the check sampled for its 1.5 s after
/// that. The check now samples while the pose settles and decides only once the pose has been steady for its 2 s,
/// with every sample it judges taken in that one steady run. What a check accepts is unchanged: the same samples,
/// rule, 1.5 s of samples and 2 s of steadiness. Times are made up, of the same shape as the log.
final class PositionCheckWhileSettlingTests: XCTestCase {
    private let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0)

    private func batch(_ count: Int, x: Float = 0) -> DepthSampleBatch {
        DepthSampleBatch(status: .sampled, samples: (0..<count).map {
            ScanAlignmentSample(position: SIMD3(x, 1, Float($0)), normal: SIMD3(1, 0, 0))
        })
    }

    private func aligned() -> ScanAlignmentResult {
        ScanAlignmentResult(sampleCount: 40, agreeingCount: 30, ignoredSampleCount: 0, medianDistanceMeters: 0.02, verdict: .aligned)
    }

    /// Found at 20.0 (tracking normal, the steady run begins), the check begins at 20.25.
    func testTheCheckIsReadyWhenThePoseHasSettledNotOneAndAHalfSecondsLater() {
        var attempt = FrameVerificationAttempt(at: 20.25, stamp: stamp)
        var time = 20.25
        while time < 22.0 - 1e-9 {
            attempt.poseSteady(since: 20.0, at: time)
            attempt.add(batch(20), at: time, stamp: stamp)
            XCTAssertNil(attempt.outcome(of: aligned(), at: time, poseSettled: false), "never before the pose has settled")
            XCTAssertFalse(attempt.shouldTryCorrection(for: aligned(), at: time, isEnabled: true, poseSettled: false))
            time += 0.5
        }
        attempt.poseSteady(since: 20.0, at: 22.0)
        XCTAssertEqual(attempt.samples.count, 80, "the samples taken while it settled count")
        XCTAssertEqual(attempt.outcome(of: aligned(), at: 22.0, poseSettled: true), .passed,
                       "2.0 s after the room was found, where it was 3.5 s")
    }

    func testACorrectionWhileItSettlesThrowsTheSamplesAway() {
        var attempt = FrameVerificationAttempt(at: 20.25, stamp: stamp)
        attempt.poseSteady(since: 20.0, at: 20.25)
        attempt.add(batch(20, x: 1), at: 20.25, stamp: stamp)
        attempt.poseSteady(since: 20.0, at: 20.75)
        attempt.add(batch(20, x: 1), at: 20.75, stamp: stamp)
        // ARKit put the origin back by 3 cm at 21.1 (task 80's field log): the steady run begins again.
        attempt.poseSteady(since: 21.1, at: 21.25)
        XCTAssertTrue(attempt.samples.isEmpty, "samples from before the correction say nothing about the frame now")
        attempt.add(batch(15, x: 2), at: 21.25, stamp: stamp)
        XCTAssertTrue(attempt.samples.allSatisfy { $0.position.x == 2 })
        XCTAssertEqual(attempt.startedAt, 21.1, accuracy: 1e-9, "the time of the attempt counts from the new steady run")
        XCTAssertNil(attempt.outcome(of: aligned(), at: 22.5, poseSettled: true), "1.5 s of samples in the new run first")
        XCTAssertEqual(attempt.outcome(of: aligned(), at: 22.6, poseSettled: true), .passed)
    }

    func testNothingCountsWhileTrackingIsNotNormal() {
        var attempt = FrameVerificationAttempt(at: 20.25, stamp: stamp)
        attempt.poseSteady(since: 20.0, at: 20.25)
        attempt.add(batch(20), at: 20.25, stamp: stamp)
        attempt.poseSteady(since: nil, at: 20.75)
        attempt.add(batch(20), at: 20.75, stamp: stamp)
        XCTAssertTrue(attempt.samples.isEmpty)
        XCTAssertEqual(attempt.framesWithDepth, 0)
        attempt.poseSteady(since: 21.0, at: 21.25)
        attempt.add(batch(10), at: 21.25, stamp: stamp)
        XCTAssertEqual(attempt.samples.count, 10)
    }

    func testAStillPoseKeepsItsSamples() {
        var attempt = FrameVerificationAttempt(at: 20.25, stamp: stamp)
        for step in 0..<4 {
            let time = 20.25 + Double(step) * 0.5
            attempt.poseSteady(since: 20.0, at: time)
            attempt.add(batch(10), at: time, stamp: stamp)
        }
        XCTAssertEqual(attempt.samples.count, 40)
        XCTAssertEqual(attempt.restarts, 0)
        XCTAssertEqual(attempt.startedAt, 20.25, "a steady run from before the check began takes nothing away")
    }

    func testTheLongestAttemptStillEndsWhileThePoseNeverSettles() {
        let attempt = FrameVerificationAttempt(at: 20, stamp: stamp)
        XCTAssertNil(attempt.outcome(of: aligned(), at: 49, poseSettled: false))
        XCTAssertEqual(attempt.outcome(of: aligned(), at: 20 + FrameVerificationRules.longestAttemptSeconds, poseSettled: false), .brokenOff)
    }

    /// Review S4: a dim room where tracking flips between normal and limited for the 10 s the check waits for the
    /// pose to settle, and the last look before the time is up finds it limited. Afterwards the check samples anyway,
    /// as it did before task 108, so it never ends as "no depth" only because of the timeout.
    func testTrackingLimitedAtTheSettleTimeoutStillLetsTheCheckSample() {
        var attempt = FrameVerificationAttempt(at: 20, stamp: stamp)
        var time = 20.0
        while time < 30 - 1e-9 {
            let limited = Int((time - 20) / 0.5) % 2 == 1
            attempt.poseSteady(since: limited ? nil : time - 0.2, at: time)
            attempt.add(batch(10), at: time, stamp: stamp)
            time += 0.5
        }
        attempt.poseSteady(since: nil, at: 29.9)
        attempt.add(batch(10), at: 29.9, stamp: stamp)
        XCTAssertTrue(attempt.samples.isEmpty, "limited at the last look")
        // The pose did not settle in its 10 s: the check stops following the steady run and decides on what it sees.
        attempt.stopsFollowingTheSteadyRun(at: 30)
        time = 30.25
        while time < 32 - 1e-9 {
            attempt.add(batch(10), at: time, stamp: stamp)
            time += 0.25
        }
        XCTAssertGreaterThan(attempt.framesWithDepth, 0)
        XCTAssertFalse(attempt.samples.isEmpty, "the samples after the timeout count")
        XCTAssertEqual(attempt.outcome(of: aligned(), at: 31.75, poseSettled: true), .passed)
    }

    func testTheSequenceChecksAtOnceAndTheCheckWaitsForTheSettle() {
        XCTAssertTrue(PositionCheckSequence.samplesWhileThePoseSettles)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 0, lastOutcome: nil), .check)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 1, lastOutcome: .failed), .check)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 2, lastOutcome: .failed), .offerTryAgain)
        XCTAssertEqual(PositionCheckSequence.step(found: false, settled: false, checksRun: 0, lastOutcome: nil), .findTheRoom)
    }
}
