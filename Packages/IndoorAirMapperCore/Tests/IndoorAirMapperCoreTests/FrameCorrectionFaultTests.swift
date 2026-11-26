import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 110: the four faults that review 5 found in putting the frame back
/// (docs/AR-SESSION-RULES.md, "Putting the frame back"), each fixed here.
final class FrameCorrectionFaultTests: XCTestCase {
    private let stamp = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 0)
    private let after = FrameStamp(scanGeneration: 1, verificationEpoch: 3, disturbance: 1)
    private let up = SIMD3<Float>(0, 1, 0)

    private func looking(degrees: Float) -> SIMD3<Float> {
        SIMD3<Float>(cos(degrees * .pi / 180), 0, sin(degrees * .pi / 180))
    }

    private func batch(lookingDegrees: Float, count: Int = 50) -> DepthSampleBatch {
        DepthSampleBatch(
            status: .sampled,
            samples: (0..<count).map { ScanAlignmentSample(position: SIMD3(Float($0), 1, 0), normal: SIMD3(1, 0, 0), source: .depth) },
            cameraForward: looking(degrees: lookingDegrees)
        )
    }

    private func correction(usedSampleIndices: [Int] = []) -> FrameCorrection {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(-0.12, 0, 0.05, 1)
        return FrameCorrection(
            transform: transform, yawDegrees: 0, shift: SIMD3(-0.12, 0, 0.05),
            matchedWallSamples: 120, residualMeters: 0.01, shareWithinResidualLimit: 0.9,
            usedSampleIndices: usedSampleIndices
        )
    }

    // MARK: - Fault 1: a correction is not always taken back

    func testATakeBackThatTheSessionRefusesStaysOwed() {
        var ledger = FrameCorrectionLedger()
        ledger.correctionApplied(correction())
        ledger.markerWasSetAnew()
        ledger.mustTakeBack(correction(), madeInGeneration: ledger.generation)
        XCTAssertNotNil(ledger.owed)
        XCTAssertTrue(ledger.blocksAPositionCheck, "no check may judge a frame that still carries a correction it never confirmed")
        XCTAssertEqual(ledger.takeBack(isCameraLive: false, frameState: .unverified), .waitForTheSession)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .restoring), .waitForTheSession)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .unverified), .takeBackNow(correction()))
        ledger.tookBack()
        XCTAssertNil(ledger.owed)
        XCTAssertFalse(ledger.blocksAPositionCheck)
        XCTAssertEqual(ledger.takenBack, 1)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .unverified), .nothingOwed)
    }

    func testAFrameThatWasHeldNeverOwesATakeBack() {
        // Held means a check passed after the correction, so it was confirmed.
        var ledger = FrameCorrectionLedger()
        ledger.correctionApplied(correction())
        ledger.confirmed()
        XCTAssertNil(ledger.owed)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .held), .nothingOwed)
    }

    func testAMarkerThatWasNeverSetOnTheCorrectedOriginLeavesNothingToTakeBack() {
        // A configuration run inside the 0.2 s before the marker is set: the session reports no
        // marker, the frame is lost, and the corrected origin is gone with it.
        var ledger = FrameCorrectionLedger()
        ledger.correctionApplied(correction())
        ledger.mustTakeBack(correction(), madeInGeneration: ledger.generation)
        XCTAssertEqual(ledger.takeBack(isCameraLive: true, frameState: .lost), .nothingOwed)
        ledger.originWasLost()
        XCTAssertNil(ledger.owed)
    }

    func testANewVisitStartsWithNothingOwed() {
        var ledger = FrameCorrectionLedger()
        ledger.correctionApplied(correction())
        ledger.markerWasSetAnew()
        ledger.mustTakeBack(correction(), madeInGeneration: ledger.generation)
        ledger = FrameCorrectionLedger()
        XCTAssertNil(ledger.owed)
        XCTAssertTrue(ledger.applied.isEmpty)
    }

    // MARK: - Fault 2: a refused take-back was still called taken back

    func testARefusedTakeBackIsNotCalledTakenBack() {
        XCTAssertEqual(FrameVerificationOutcome.afterTheTakeBack(of: .correctionTakenBack, wasTakenBack: true), .correctionTakenBack)
        XCTAssertEqual(FrameVerificationOutcome.afterTheTakeBack(of: .correctionTakenBack, wasTakenBack: false), .correctionStillToTakeBack)
        XCTAssertEqual(FrameVerificationOutcome.afterTheTakeBack(of: .brokenOff, wasTakenBack: false), .brokenOff)
        XCTAssertEqual(FrameVerificationOutcome.afterTheTakeBack(of: .passed, wasTakenBack: false), .passed)
        XCTAssertTrue(FrameVerificationOutcome.correctionStillToTakeBack.undoesTheCorrection)
        XCTAssertTrue(FrameVerificationOutcome.correctionStillToTakeBack.countsAsAttempt)
        XCTAssertEqual(
            PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: .correctionStillToTakeBack), .offerTryAgain,
            "no quiet check while the frame still carries the correction"
        )
    }

    // MARK: - Fault 3: every view since the attempt began counted as a view of the estimate

    func testOnlyTheViewsOfTheSamplesTheEstimateUsedDoNotCount() {
        // The person looked all around the room first; the estimate rested on the last two views.
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        var time = 100.0
        for degrees in stride(from: Float(0), to: 360, by: 60) {
            attempt.add(batch(lookingDegrees: degrees), at: time, stamp: stamp)
            time += 0.5
        }
        // Views at 240 and 300 degrees: samples 200 to 299.
        attempt.correctionWasApplied(correction(usedSampleIndices: Array(200..<300)), at: time)
        attempt.add(batch(lookingDegrees: 120), at: time + 0.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50, "the view at 120 degrees was not used by the estimate, so it is new evidence")
        attempt.add(batch(lookingDegrees: 250), at: time + 1, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50, "a view within 30 degrees of one the estimate used is no new evidence")
    }

    func testViewsWhoseSamplesWereDroppedDoNotCountForTheEstimate() {
        // The attempt keeps the newest samples only. A view whose samples are gone was not used.
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0, count: FrameVerificationRules.maximumSampleCount), at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 90, count: FrameVerificationRules.maximumSampleCount), at: 100.5, stamp: stamp)
        XCTAssertEqual(attempt.samples.count, FrameVerificationRules.maximumSampleCount)
        attempt.correctionWasApplied(correction(), at: 101)
        attempt.add(batch(lookingDegrees: 0), at: 101.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50, "the view at 0 degrees had no sample left when the estimate was made")
        attempt.add(batch(lookingDegrees: 95), at: 102, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50, "the view at 90 degrees was the estimate's")
    }

    func testACorrectionFromSamplesOfElsewhereNamesItsOwnViews() {
        // The come back estimates from the samples of the settle, before the check began.
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.correctionWasApplied(correction(), estimatedFromViews: [looking(degrees: 10)], at: 100)
        attempt.add(batch(lookingDegrees: 20), at: 100.5, stamp: after)
        XCTAssertEqual(attempt.samples.count, 0)
        attempt.add(batch(lookingDegrees: 45), at: 101, stamp: after)
        XCTAssertEqual(attempt.samples.count, 50)
    }

    // MARK: - Fault 4: the strict rule after a correction asked 80 percent of every room

    func testTheRuleAfterACorrectionComparesWithTheScan() {
        let scan = ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 180, ignoredSampleCount: 0, medianDistanceMeters: 0.12,
            verdict: .aligned, floorSampleCount: 200, floorOffsetMeters: 0.01, reason: nil, depthSampleCount: 400
        )
        let rule = ScanAlignmentRule.afterACorrection(after: scan)
        XCTAssertEqual(rule.toleranceMeters, Double(FrameCorrectionConstants.residualLimitMeters), accuracy: 1e-6)
        XCTAssertEqual(rule.minimumShare, 0.36, accuracy: 1e-6, "0.8 times the 0.45 of the scan")
        XCTAssertEqual(rule.largestMedianMeters, 0.14, accuracy: 1e-6, "the median of the scan and 2 cm")
        XCTAssertTrue(rule.needsTheFloor)
        XCTAssertEqual(ScanAlignmentRule.afterACorrection(after: nil), .afterACorrection, "no scan numbers: the fixed strict rule")

        var clean = scan
        clean.agreeingCount = 396
        clean.medianDistanceMeters = 0.01
        let strict = ScanAlignmentRule.afterACorrection(after: clean)
        XCTAssertEqual(strict.minimumShare, 0.792, accuracy: 1e-6)
        XCTAssertEqual(strict.largestMedianMeters, Double(FrameCorrectionConstants.residualLimitMeters), accuracy: 1e-6)
    }

    func testTheAttemptUsesTheRuleOfTheScanAfterACorrection() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: stamp)
        attempt.add(batch(lookingDegrees: 0), at: 100, stamp: stamp)
        attempt.correctionWasApplied(correction(), at: 101)
        let scan = ScanAlignmentResult(
            sampleCount: 400, agreeingCount: 180, ignoredSampleCount: 0, medianDistanceMeters: 0.12,
            verdict: .aligned, floorSampleCount: 200, floorOffsetMeters: 0.01, reason: nil, depthSampleCount: 400
        )
        XCTAssertEqual(attempt.rule(basedOn: .ofToday, scan: scan), .afterACorrection(after: scan))
        XCTAssertEqual(FrameVerificationAttempt(at: 100, stamp: stamp).rule(basedOn: .ofToday, scan: scan), .ofToday)
    }
}
