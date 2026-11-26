import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 110, the review of the app side: each finding fixed here, and the observation that a correction must not make
/// a come back slower than it would have been.
final class ComeBackReviewFixTests: XCTestCase {
    private let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0)
    private let after = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 1)

    private func looking(degrees: Float) -> SIMD3<Float> {
        SIMD3<Float>(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180))
    }

    private func batch(lookingDegrees: Float, count: Int = 50) -> DepthSampleBatch {
        DepthSampleBatch(
            status: .sampled,
            samples: (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0)) },
            cameraForward: looking(degrees: lookingDegrees)
        )
    }

    private func correction() -> FrameCorrection {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(-0.04, 0, 0.02, 1)
        return FrameCorrection(
            transform: transform, yawDegrees: 0.4, shift: SIMD3(-0.04, 0, 0.02),
            matchedWallSamples: 300, residualMeters: 0.01, shareWithinResidualLimit: 0.9
        )
    }

    /// A check that saw the room in three directions and found it off.
    private let wrong = ScanAlignmentResult(
        sampleCount: 400, agreeingCount: 20, ignoredSampleCount: 0, medianDistanceMeters: 0.2, verdict: .suspect,
        floorSampleCount: 200, floorOffsetMeters: 0.004, reason: .wallsDoNotMatch, wallDirectionCount: 3
    )
    private let tooLittle = ScanAlignmentResult(
        sampleCount: 10, agreeingCount: 10, ignoredSampleCount: 0, medianDistanceMeters: 0.01, verdict: .insufficientData,
        reason: .tooFewWallDirections, wallDirectionCount: 1
    )

    /// A come back's check: corrected at 110 from the settle's views, taken back at 122.
    private func takenBackAttempt() -> FrameVerificationAttempt {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0), at: 108, stamp: stamp)
        attempt.correctionWasApplied(correction(), estimatedFromViews: [looking(degrees: 0)], at: 110)
        attempt.add(batch(lookingDegrees: 90), at: 112, stamp: after)
        attempt.correctionWasTakenBack(at: 122)
        return attempt
    }

    // MARK: - Should-fix 1: a take-back from an old check never lands in a new visit

    func testATakeBackFromAnEarlierFrameIsNeverOwedInTheNewOne() {
        var ledger = FrameCorrectionLedger(generation: 7)
        XCTAssertFalse(ledger.mustTakeBack(correction(), madeInGeneration: 6), "the run that began frame 7 threw that correction away")
        XCTAssertNil(ledger.owed)
        XCTAssertFalse(ledger.blocksAPositionCheck)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .unverified), .nothingOwed, "nothing to move in the new frame")
        XCTAssertTrue(ledger.mustTakeBack(correction(), madeInGeneration: 7))
        XCTAssertEqual(ledger.owed, correction())
        XCTAssertTrue(ledger.isOfTheFrame(7))
        XCTAssertFalse(ledger.isOfTheFrame(6))
    }

    // MARK: - Minor 2: "applied" only once the origin really moved

    func testACorrectionTheSessionRefusedIsNotCalledApplied() {
        let decided = ComeBackCorrection.Decision.apply(correction())
        let refused = ComeBackCorrection.decision(decided, afterTheOriginMoved: false)
        XCTAssertEqual(refused, .none(.sessionNotReady, detail: ComeBackCorrection.sizeText(correction())))
        XCTAssertTrue(ComeBackCorrection.recordLine(refused, settleSamples: 300).hasPrefix("come back correction: none reason=sessionNotReady shift="))
        XCTAssertEqual(ComeBackCorrection.decision(decided, afterTheOriginMoved: true), decided)
        XCTAssertEqual(ComeBackCorrection.decision(.none(.notNeeded, detail: ""), afterTheOriginMoved: false), .none(.notNeeded, detail: ""))
        var measures = ComeBackMeasures()
        measures.decided(refused)
        XCTAssertNil(measures.correction, "the measures never count a correction that didn't move anything")
        XCTAssertTrue(measures.recordLine.contains("correction=none reason=sessionNotReady"))
    }

    // MARK: - Minor 3: the check after a take-back has its full time

    func testTheCheckAfterATakeBackIsNotCutShortByTheLongestAttempt() {
        let attempt = takenBackAttempt()
        // 31 s after the check began, 9 s after the take-back, the pose still settling.
        XCTAssertNil(attempt.outcome(of: tooLittle, at: 131, poseSettled: false), "the longest attempt counts from the take-back")
        XCTAssertEqual(attempt.outcome(of: tooLittle, at: 122 + FrameVerificationRules.longestAttemptSeconds, poseSettled: false), .brokenOff)
    }

    func testTheCheckAfterATakeBackEndsAsAFailureSoTheQuietRetriesRun() {
        var attempt = takenBackAttempt()
        var time = 122.5
        var outcome: FrameVerificationOutcome?
        while outcome == nil, time < 160 {
            attempt.add(batch(lookingDegrees: 180), at: time, stamp: after)
            outcome = attempt.outcome(of: wrong, at: time)
            time += 0.5
        }
        XCTAssertEqual(outcome, .failed, "a full 10 s from the take-back, not broken off at 30 s from the start")
        XCTAssertGreaterThanOrEqual(time - 0.5, 122 + FrameVerificationRules.timeLimitSeconds)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 1, lastOutcome: outcome), .check)
    }

    // MARK: - Minor 4: lining up the room is never a dead end

    func testLiningUpTheRoomOffersFindTheRoom() {
        XCTAssertEqual(CornerLineUpPhase.liningUp.buttons, [.findTheRoom])
    }

    // MARK: - Minor 5 and 6: the true reason, and only buttons that are on the banner

    func testTheSessionRefusingTheCornersAsksToLookAtTheWalls() {
        XCTAssertEqual(CornerLineUp.refusalWhenTheSessionIsNotReady, .tooLittleSeen)
        XCTAssertEqual(CornerLineUpTexts.refused(CornerLineUp.refusalWhenTheSessionIsNotReady), "Look at the walls for a moment, then tap two corners again.")
    }

    func testARoomModelThatCannotBeReadSaysSo() {
        let line = CornerLineUpTexts.refused(.roomModelUnreadable)
        XCTAssertNotEqual(line, CornerLineUpTexts.refused(.roomHasTooFewCorners))
        XCTAssertNotEqual(line, CornerLineUpTexts.refused(.doesNotFit))
        XCTAssertFalse(line.contains("corners to line it up"), "the scan's corners are not the reason")
        XCTAssertTrue(CornerLineUpTexts.every.contains(line))
        XCTAssertTrue(AppMessage.annotateCornersAgain.texts.contains(line))
        XCTAssertEqual(CornerLineUpTexts.kind(of: .roomModelUnreadable), .shouldKnow)
        XCTAssertTrue(CornerLineUpPhase.refused(.roomModelUnreadable).takesATap, "reading it may work on the next try")
        XCTAssertEqual(CornerLineUpPhase.refused(.roomModelUnreadable).buttons, [.findTheRoom])
    }

    func testABannerNeverNamesAButtonItDoesNotShow() {
        XCTAssertEqual(CornerLineUpPhase.refused(.roomHasTooFewCorners).buttons, [.findTheRoom, .openReview])
        XCTAssertEqual(CornerLineUpButton.openReview.title, AnnotateFramePresentation.openReviewTitle)
        let refusals: [CornerLineUp.Refusal] = [.tapsTooClose, .noCornersFit, .cannotTell, .doesNotFit, .tooLittleSeen, .noFloorReading,
                                                .roomHasTooFewCorners, .roomModelUnreadable]
        let phases = refusals.map(CornerLineUpPhase.refused) + [.gettingReady, .firstCorner, .secondCorner, .liningUp, .checkFailed]
        for phase in phases {
            if phase.line.contains("Review in 3D") {
                XCTAssertTrue(phase.buttons.contains(.openReview), "\(phase.line) names Review in 3D")
            }
            if phase.line.lowercased().contains("find the room") {
                XCTAssertTrue(phase.buttons.contains(.findTheRoom), "\(phase.line) names Find the Room")
            }
        }
    }

    // MARK: - Minor 7: after the corners the lines say the corners set the room

    func testTheLinesAfterTheCornersSayTheCornersSetTheRoom() {
        let marker = ComeBackRecordLines.markerSeen(byCorners: true, seconds: 4.2, tracking: "normal")
        XCTAssertFalse(marker.contains("marker of the map"))
        XCTAssertTrue(marker.contains("since Line Up by Corners"))
        let set = ComeBackRecordLines.roomFound(
            byCorners: true, seconds: 4.2, secondsSinceTheComeBackBegan: 31.5, trackingOnTheWay: "limited>normal", markerOff: "0.0010 m 0.020 degrees"
        )
        XCTAssertFalse(set.contains("ROOM FOUND"))
        XCTAssertTrue(set.hasPrefix("corner line up: the room is set from the corners after 4.2 s since Line Up by Corners, 31.5 s since the come back began"))
        let selfTest = ComeBackRecordLines.selfTest(byCorners: true, seconds: 4.2, secondsSinceTheComeBackBegan: 31.5, trackingOnTheWay: "normal")
        XCTAssertEqual(selfTest, "comeBack set by corners afterSeconds=4.2 sinceComeBackSeconds=31.5 trackingOnTheWay=normal")

        // The saved map's own lines stay as they were.
        XCTAssertEqual(ComeBackRecordLines.markerSeen(byCorners: false, seconds: 3, tracking: "normal"),
                       "come back: the marker of the map is in the session after 3.0 s, tracking normal")
        XCTAssertEqual(ComeBackRecordLines.roomFound(byCorners: false, seconds: 3, secondsSinceTheComeBackBegan: 3, trackingOnTheWay: "normal", markerOff: "unknown"),
                       "come back: ROOM FOUND after 3.0 s, tracking on the way normal, marker off the origin by unknown")
        XCTAssertEqual(ComeBackRecordLines.selfTest(byCorners: false, seconds: 3, secondsSinceTheComeBackBegan: 3, trackingOnTheWay: "normal"),
                       "comeBack found afterSeconds=3.0 trackingOnTheWay=normal")
    }

    // MARK: - Minor 8: the take-back itself

    func testATakeBackMakesTheCheckTheOrdinaryCheckOfTheFrameAsItWas() {
        var attempt = takenBackAttempt()
        XCTAssertNil(attempt.pendingCorrection)
        XCTAssertTrue(attempt.samples.isEmpty)
        XCTAssertEqual(attempt.framesWithDepth, 0)
        XCTAssertEqual(attempt.startedAt, 122, "its clock runs from the take-back")
        XCTAssertEqual(attempt.corrections, 1)
        XCTAssertFalse(attempt.shouldTryCorrection(for: wrong, at: 140, isEnabled: true), "no second correction in this check")
        let ordinary = ScanAlignmentRule.forThePositionCheck(after: nil)
        XCTAssertEqual(attempt.rule(basedOn: ordinary), ordinary, "judged by the ordinary rule again")
        XCTAssertFalse(attempt.mustUndoCorrection(whenEndingWith: .brokenOff), "nothing left to take back")
        // Every view counts again, also the settle's own.
        attempt.add(batch(lookingDegrees: 0), at: 122.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50)
    }

    // MARK: - The observation: a correction never makes a come back slower

    func testNoCorrectionWhenTheCheckWouldPassWithoutIt() {
        let estimate = FrameCorrectionEstimate.correction(correction())
        XCTAssertEqual(
            ComeBackCorrection.decision(estimate: estimate, isComeBack: true, isEnabled: true, correctionsSoFar: 0, checkPassesWithoutIt: true),
            .none(.passesWithoutIt, detail: ComeBackCorrection.sizeText(correction())),
            "a check that passes on the settle's samples would only wait for a turn or 10 s more"
        )
        XCTAssertEqual(
            ComeBackCorrection.decision(estimate: estimate, isComeBack: true, isEnabled: true, correctionsSoFar: 0, checkPassesWithoutIt: false),
            .apply(correction())
        )
    }
}
