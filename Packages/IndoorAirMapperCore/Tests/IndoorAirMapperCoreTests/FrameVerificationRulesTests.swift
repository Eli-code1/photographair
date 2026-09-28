import XCTest
@testable import IndoorAirMapperCore

/// How an attempt to confirm the position of the iPad in the room is run, and when the session
/// has to be run again.
final class FrameVerificationRulesTests: XCTestCase {
    private func result(_ verdict: ScanAlignmentVerdict) -> ScanAlignmentResult {
        ScanAlignmentResult(sampleCount: 40, agreeingCount: 20, ignoredSampleCount: 0, medianDistanceMeters: 0.03, verdict: verdict)
    }

    // MARK: - One attempt

    func testAnAlignedResultPasses() {
        XCTAssertEqual(FrameVerificationRules.step(result: result(.aligned), elapsedSeconds: 2), .passed)
    }

    func testAnAlignedResultFromTheFirstLookIsNotEnough() {
        // One view of the room is one direction. The user is asked to look around.
        XCTAssertEqual(FrameVerificationRules.step(result: result(.aligned), elapsedSeconds: 0.5), .keepSampling)
    }

    func testWhileTheResultIsNotAlignedSamplingGoesOnUntilTheTimeLimit() {
        let limit = FrameVerificationRules.timeLimitSeconds
        for verdict in [ScanAlignmentVerdict.suspect, .insufficientData] {
            XCTAssertEqual(FrameVerificationRules.step(result: result(verdict), elapsedSeconds: 1), .keepSampling)
            XCTAssertEqual(FrameVerificationRules.step(result: result(verdict), elapsedSeconds: limit - 0.1), .keepSampling)
            XCTAssertEqual(FrameVerificationRules.step(result: result(verdict), elapsedSeconds: limit), .failed)
        }
    }

    func testAnAlignedResultAtTheTimeLimitPasses() {
        let limit = FrameVerificationRules.timeLimitSeconds
        XCTAssertEqual(FrameVerificationRules.step(result: result(.aligned), elapsedSeconds: limit + 1), .passed)
    }

    func testConstants() {
        XCTAssertEqual(FrameVerificationRules.timeLimitSeconds, 10)
        XCTAssertEqual(FrameVerificationRules.minimumSeconds, 1.5)
        XCTAssertEqual(FrameVerificationRules.secondsBetweenSamples, 0.5)
        XCTAssertEqual(FrameVerificationRules.maximumSampleCount, 1200)
    }

    func testTheNewestSamplesAreKept() {
        let samples = (0..<1500).map { ScanAlignmentSample(position: SIMD3(Float($0), 0, 0), normal: nil) }
        let kept = FrameVerificationRules.limited(samples)
        XCTAssertEqual(kept.count, FrameVerificationRules.maximumSampleCount)
        XCTAssertEqual(kept.last?.position.x, 1499)
    }

    func testTheVerifyingText() {
        XCTAssertEqual(
            WorldFrameTexts.verifyingMessage,
            "Checking the iPad's position in the room. Look around slowly at the walls and the floor."
        )
    }

    // MARK: - The walk test

    func testTheWalkTestPassesWhenBothPointsAreWithinFiveCentimeters() {
        XCTAssertTrue(FrameVerificationRules.walkTestPasses(distanceMeters: 0.049, secondPlacementWasRefused: false))
        XCTAssertFalse(FrameVerificationRules.walkTestPasses(distanceMeters: 0.051, secondPlacementWasRefused: false))
        XCTAssertFalse(FrameVerificationRules.walkTestPasses(distanceMeters: 1.247, secondPlacementWasRefused: false))
    }

    func testTheWalkTestPassesWhenTheSecondPlacementWasRefused() {
        XCTAssertTrue(FrameVerificationRules.walkTestPasses(distanceMeters: nil, secondPlacementWasRefused: true))
    }

    func testTheWalkTestFailsWithoutADistanceAndWithoutARefusal() {
        XCTAssertFalse(FrameVerificationRules.walkTestPasses(distanceMeters: nil, secondPlacementWasRefused: false))
    }

    // MARK: - Running the session again

    func testASessionThatAlreadyRunsTheAnnotationConfigurationIsNotRunAgain() {
        for state in [WorldFrameState.held, .unverified, .restoring] {
            XCTAssertFalse(SessionLifetimeRules.mustRunConfiguration(
                isSessionRunning: true, runsAnnotationConfiguration: true, frameState: state, captureHasJustEnded: false
            ), "\(state)")
        }
    }

    func testTheSwitchAfterAScanRunsTheConfiguration() {
        XCTAssertTrue(SessionLifetimeRules.mustRunConfiguration(
            isSessionRunning: true, runsAnnotationConfiguration: false, frameState: .held, captureHasJustEnded: true
        ))
    }

    func testAfterACaptureTheConfigurationIsAlwaysRun() {
        // Measured on the iPad: after a second scan in one launch the session's configuration
        // already looked like the annotation configuration (the reset before the capture had
        // run it). The run was skipped, and the camera view stayed black with live frames.
        XCTAssertTrue(SessionLifetimeRules.mustRunConfiguration(
            isSessionRunning: true, runsAnnotationConfiguration: true, frameState: .held, captureHasJustEnded: true
        ))
    }

    func testTryAgainAfterALostFrameRunsTheConfiguration() {
        XCTAssertTrue(SessionLifetimeRules.mustRunConfiguration(
            isSessionRunning: true, runsAnnotationConfiguration: true, frameState: .lost, captureHasJustEnded: false
        ))
    }

    func testASessionThatDoesNotRunIsRun() {
        XCTAssertTrue(SessionLifetimeRules.mustRunConfiguration(
            isSessionRunning: false, runsAnnotationConfiguration: true, frameState: .notEstablished, captureHasJustEnded: false
        ))
    }
}
