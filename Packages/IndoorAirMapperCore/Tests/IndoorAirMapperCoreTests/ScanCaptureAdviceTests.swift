import XCTest
import simd
@testable import IndoorAirMapperCore

/// What can be known during a capture is said during the capture. The owner scanned a room,
/// learned on the completion screen that the scan could not be used, and scanned again:
/// it "should have told me before I went through all the work".
final class ScanCaptureAdviceTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)

    private func wall(_ normal: SIMD3<Float>, count: Int) -> [ScanAlignmentSample] {
        (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.2, 1.2, 0), normal: normal) }
    }

    private func floor(count: Int, height: Float = -1.3) -> [ScanAlignmentSample] {
        (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0) * 0.2, height, 1), normal: up) }
    }

    private let complete = ScanCoverage(wallSampleCount: 40, wallDirectionCount: 2, floorSampleCount: 24)

    // MARK: - Coverage

    func testCoverageCountsWallsDirectionsAndTheFloor() {
        let samples = wall(SIMD3(1, 0, 0), count: 10) + wall(SIMD3(-1, 0, 0), count: 6) + wall(SIMD3(0, 0, 1), count: 5)
            + floor(count: 24) + floor(count: 30, height: -0.56)
        let coverage = ScanCoverage.of(samples)
        XCTAssertEqual(coverage.wallSampleCount, 21)
        // Opposite walls are one direction.
        XCTAssertEqual(coverage.wallDirectionCount, 2)
        // The table top at -0.56 is not the floor.
        XCTAssertEqual(coverage.floorSampleCount, 24)
    }

    func testAFloorOfSevenSamplesIsNotSeenYet() {
        // Changed with task 38. Before, 7 samples counted as the floor.
        let coverage = ScanCoverage.of(wall(SIMD3(1, 0, 0), count: 10) + floor(count: 7) + floor(count: 9, height: -0.56))
        XCTAssertFalse(coverage.hasEnoughFloor)
        XCTAssertLessThan(coverage.floorSampleCount, ScanAlignmentConstants.minimumFloorSampleCount)
    }

    func testADirectionWithAFewSamplesDoesNotCount() {
        let samples = wall(SIMD3(1, 0, 0), count: 10) + wall(SIMD3(0, 0, 1), count: ScanAlignmentConstants.minimumSamplesPerDirection - 1)
        XCTAssertEqual(ScanCoverage.of(samples).wallDirectionCount, 1)
    }

    func testNormalsThatDifferALittleAreOneDirection() {
        let tilted = SIMD3<Float>(cos(10 * .pi / 180), 0, sin(10 * .pi / 180))
        let samples = wall(SIMD3(1, 0, 0), count: 5) + wall(tilted, count: 5)
        XCTAssertEqual(ScanCoverage.of(samples).wallDirectionCount, 1)
    }

    func testNoSamplesCoverNothing() {
        XCTAssertEqual(ScanCoverage.of([]), ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0))
    }

    func testWhatIsEnoughIsWhatTheCheckNeeds() {
        XCTAssertTrue(complete.isEnoughForTheCheck)
        XCTAssertFalse(ScanCoverage(wallSampleCount: 7, wallDirectionCount: 2, floorSampleCount: 24).isEnoughForTheCheck)
        XCTAssertFalse(ScanCoverage(wallSampleCount: 40, wallDirectionCount: 1, floorSampleCount: 24).isEnoughForTheCheck)
        XCTAssertFalse(ScanCoverage(wallSampleCount: 40, wallDirectionCount: 2, floorSampleCount: 19).isEnoughForTheCheck)
    }

    // MARK: - Problems

    private func problems(
        tracking: TrackingCondition = .normal,
        notNormalFor seconds: TimeInterval = 0,
        coverage: ScanCoverage? = nil,
        elapsed: TimeInterval = 30
    ) -> [ScanCaptureProblem] {
        ScanCaptureAdvice.problems(
            tracking: tracking, secondsTrackingNotNormal: seconds, coverage: coverage ?? complete, elapsedSeconds: elapsed
        )
    }

    func testAGoodCaptureHasNoProblems() {
        XCTAssertEqual(problems(), [])
        XCTAssertNil(ScanCaptureAdvice.warning(for: problems()))
        XCTAssertNil(ScanCaptureAdvice.finishHint(for: problems()))
    }

    func testAMomentOfTroubleIsNotReported() {
        for condition in [TrackingCondition.excessiveMotion, .insufficientFeatures, .relocalizing, .notAvailable, .limitedForUnknownReason] {
            XCTAssertEqual(problems(tracking: condition, notNormalFor: 1.5), [], "\(condition)")
        }
    }

    func testTroubleThatLastsIsReportedWithWhatToDo() {
        XCTAssertEqual(problems(tracking: .excessiveMotion, notNormalFor: 2), [.movingTooFast])
        XCTAssertEqual(problems(tracking: .limitedForUnknownReason, notNormalFor: 2), [.movingTooFast])
        XCTAssertEqual(problems(tracking: .insufficientFeatures, notNormalFor: 2), [.tooLittleDetail])
        XCTAssertEqual(problems(tracking: .relocalizing, notNormalFor: 2), [.positionLost])
        XCTAssertEqual(problems(tracking: .notAvailable, notNormalFor: 2), [.positionLost])
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.movingTooFast]), "Move the iPad more slowly.")
        XCTAssertEqual(
            ScanCaptureAdvice.warning(for: [.tooLittleDetail]),
            "Point the iPad at something with more detail, like furniture or a doorway."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.warning(for: [.positionLost]),
            "The iPad lost its place in the room. Point it at a part of the room you already scanned."
        )
    }

    func testTheWarningsAreTheTextsOfTheOnePlace() {
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.movingTooFast]), PositionSensingAdvice.message(for: .excessiveMotion, lastingSeconds: 5))
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.tooLittleDetail]), PositionSensingAdvice.message(for: .insufficientFeatures, lastingSeconds: 5))
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.positionLost]), PositionSensingAdvice.message(for: .relocalizing, lastingSeconds: 5))
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.startingUp]), PositionSensingAdvice.message(for: .initializing, lastingSeconds: 5))
    }

    func testTheStartOfACaptureIsNoProblem() {
        // The iPad gets ready, and nothing has been seen yet.
        let nothing = ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0)
        let atStart = problems(tracking: .initializing, notNormalFor: 3, coverage: nothing, elapsed: 3)
        XCTAssertEqual(atStart, [.tooShort(secondsLeft: 9)])
        XCTAssertNil(ScanCaptureAdvice.warning(for: atStart))
    }

    func testGettingReadyForLongerThanThreeSecondsIsSaid() {
        let nothing = ScanCoverage(wallSampleCount: 0, wallDirectionCount: 0, floorSampleCount: 0)
        let slowStart = problems(tracking: .initializing, notNormalFor: 3.5, coverage: nothing, elapsed: 4)
        XCTAssertEqual(slowStart, [.startingUp, .tooShort(secondsLeft: 8)])
        XCTAssertEqual(ScanCaptureAdvice.warning(for: slowStart), "Getting ready. Move the iPad slowly from side to side.")
    }

    func testWhatIsStillMissingIsReportedOnceTheCaptureHasRunForAWhile() {
        let noFloor = ScanCoverage(wallSampleCount: 40, wallDirectionCount: 2, floorSampleCount: 0)
        XCTAssertEqual(problems(coverage: noFloor, elapsed: 5), [.tooShort(secondsLeft: 7)])
        XCTAssertEqual(problems(coverage: noFloor, elapsed: 8), [.tooShort(secondsLeft: 4), .floorMissing])
        XCTAssertEqual(problems(coverage: noFloor, elapsed: 30), [.floorMissing])

        let oneSide = ScanCoverage(wallSampleCount: 40, wallDirectionCount: 1, floorSampleCount: 24)
        XCTAssertEqual(problems(coverage: oneSide), [.secondWallDirectionMissing])
        let noWalls = ScanCoverage(wallSampleCount: 3, wallDirectionCount: 0, floorSampleCount: 24)
        XCTAssertEqual(problems(coverage: noWalls), [.wallsMissing])
    }

    func testTrackingComesFirst() {
        let noFloor = ScanCoverage(wallSampleCount: 40, wallDirectionCount: 2, floorSampleCount: 0)
        let found = problems(tracking: .relocalizing, notNormalFor: 3, coverage: noFloor)
        XCTAssertEqual(found, [.positionLost, .floorMissing])
        XCTAssertEqual(ScanCaptureAdvice.warning(for: found), ScanCaptureAdvice.warning(for: [.positionLost]))
    }

    func testTheWarningSaysWhatToPointAt() {
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.floorMissing]), "Point the iPad at the floor too.")
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.secondWallDirectionMissing]), "Point the iPad at the walls on another side of the room too.")
        XCTAssertEqual(ScanCaptureAdvice.warning(for: [.wallsMissing]), "Point the iPad at the walls.")
        XCTAssertNil(ScanCaptureAdvice.warning(for: [.tooShort(secondsLeft: 4)]))
    }

    // MARK: - What "Finish Room" still needs

    func testTheFinishHintSaysWhatIsStillMissing() {
        XCTAssertEqual(ScanCaptureAdvice.finishHint(for: [.tooShort(secondsLeft: 8)]), "Keep scanning: 8 s")
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.tooShort(secondsLeft: 4), .floorMissing]),
            "Keep scanning: 4 s. Still missing: the floor."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.secondWallDirectionMissing, .floorMissing]),
            "Still missing: walls on a second side, the floor. Without them the app cannot check the scan."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.floorMissing]),
            // Changed with task 38: without the floor the check goes by the walls.
            "Still missing: the floor. Without it the app cannot check the height of the floor."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.positionLost]),
            "Wait until the iPad has found its place again before you finish."
        )
        XCTAssertEqual(ScanCaptureAdvice.finishHint(for: [.startingUp]), "Wait until the iPad is ready before you finish.")
    }

    func testFinishingIsNotAllowedWhileThePlaceIsLostOrTheCaptureIsTooShort() {
        XCTAssertFalse(ScanCaptureAdvice.isFinishAllowed(with: [.tooShort(secondsLeft: 1)]))
        XCTAssertFalse(ScanCaptureAdvice.isFinishAllowed(with: [.positionLost]))
        XCTAssertFalse(ScanCaptureAdvice.isFinishAllowed(with: [.startingUp]))
        // What is missing does not lock the button: a room can have no floor in sight.
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: [.floorMissing, .secondWallDirectionMissing]))
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: [.movingTooFast]))
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: []))
    }

    // MARK: - The collector covers the whole capture

    func testSamplesFromTheEndOfALongCaptureAreKept() {
        // The user looks at the floor after a minute. That must reach the check.
        var collector = ScanAlignmentSampleCollector()
        var time = 0.0
        while time < 60 {
            if collector.isDue(at: time) {
                collector.add(wall(SIMD3(1, 0, 0), count: 16), at: time)
            }
            time += 0.25
        }
        while time < 70 {
            if collector.isDue(at: time) {
                collector.add(floor(count: 16), at: time)
            }
            time += 0.25
        }
        XCTAssertLessThanOrEqual(collector.samples.count, ScanAlignmentConstants.maximumSamplesDuringCapture + ScanAlignmentConstants.thinningSlack)
        XCTAssertGreaterThanOrEqual(ScanCoverage.of(collector.samples).floorSampleCount, ScanAlignmentConstants.minimumFloorSampleCount)
        XCTAssertGreaterThan(ScanCoverage.of(collector.samples).wallSampleCount, 50)
    }

    // MARK: - The completion screen

    func testWhenThePositionIsNotConfirmedCheckingItIsTheFirstOffer() {
        for verdict in [ScanAlignmentVerdict.aligned, .suspect, .insufficientData] {
            let actions = ScanRules.completionActions(verdict: verdict, frameIsVerified: false, canCheckPosition: true)
            XCTAssertEqual(actions, [.checkPosition, .done, .scanAgain], "\(verdict)")
        }
        XCTAssertEqual(ScanRules.completionActions(verdict: nil, frameIsVerified: false, canCheckPosition: true), [.checkPosition, .done, .scanAgain])
    }

    func testWhenThePositionCannotBeCheckedAnyMoreScanningAgainIsStillLast() {
        let actions = ScanRules.completionActions(verdict: .insufficientData, frameIsVerified: false, canCheckPosition: false)
        XCTAssertEqual(actions, [.done, .scanAgain])
    }

    func testWithAVerifiedFrameTheVerdictDecides() {
        XCTAssertEqual(ScanRules.completionActions(verdict: .aligned, frameIsVerified: true, canCheckPosition: false), [.continueToAnnotation, .done])
        XCTAssertEqual(ScanRules.completionActions(verdict: .suspect, frameIsVerified: true, canCheckPosition: false), [.scanAgain, .continueAnyway, .done])
        XCTAssertEqual(ScanRules.completionActions(verdict: .insufficientData, frameIsVerified: true, canCheckPosition: false), [.continueUnchecked, .scanAgain, .done])
        XCTAssertEqual(ScanRules.completionActions(verdict: nil, frameIsVerified: true, canCheckPosition: false), [.scanAgain, .done])
    }

    func testTheTextsOfTheCompletionScreen() {
        XCTAssertEqual(ScanCompletionAction.checkPosition.title, "Check Position")
        XCTAssertEqual(ScanCompletionAction.scanAgain.title, "Scan Again")
        XCTAssertEqual(
            ScanRules.completionMessageWhilePositionIsNotConfirmed,
            // Changed with task 38, here and below: what to do comes first.
            "Tap Check Position and look around slowly at the walls and the floor. "
                + "Your room scan is saved. Nothing can be placed until the app knows where the iPad is in the room."
        )
        XCTAssertEqual(
            ScanRules.scanAgainReplacesNote,
            "Use Scan Again only when Check Position does not help. It replaces this scan."
        )
    }
}

extension ScanCaptureAdviceTests {
    func testFinishRoomIsNotLockedForEver() {
        // A place that stays lost would leave Cancel as the only way out, and Cancel throws
        // the capture away. After a while finishing is allowed, and the check decides.
        let limit = ScanCaptureAdvice.longestFinishLockSeconds
        XCTAssertEqual(limit, 10)
        XCTAssertFalse(ScanCaptureAdvice.isFinishAllowed(with: [.positionLost], troubleSeconds: limit))
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: [.positionLost], troubleSeconds: limit + 0.1))
        XCTAssertTrue(ScanCaptureAdvice.isFinishAllowed(with: [.startingUp], troubleSeconds: limit + 0.1))
        // The minimum time of a capture is not touched by that.
        XCTAssertFalse(ScanCaptureAdvice.isFinishAllowed(with: [.positionLost, .tooShort(secondsLeft: 2)], troubleSeconds: limit + 5))
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.positionLost], troubleSeconds: limit + 0.1),
            "The iPad has not found its place again. You can finish: the app checks the scan afterwards."
        )
        XCTAssertEqual(
            ScanCaptureAdvice.finishHint(for: [.positionLost], troubleSeconds: 3),
            "Wait until the iPad has found its place again before you finish."
        )
    }

    func testTheNoteAboutScanAgainWhenThePositionCanNoLongerBeChecked() {
        XCTAssertEqual(ScanRules.scanAgainNote(canCheckPosition: true), ScanRules.scanAgainReplacesNote)
        XCTAssertEqual(ScanRules.scanAgainNote(canCheckPosition: false), "Use Scan Again to make a new scan. It replaces this scan.")
    }
}
