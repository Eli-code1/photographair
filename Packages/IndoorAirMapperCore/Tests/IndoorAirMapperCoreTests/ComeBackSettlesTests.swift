import XCTest
@testable import IndoorAirMapperCore

/// Task 80: coming back to a room settles before it checks, checks again quietly, says where
/// it is in one line, keeps the best map, and draws on the true floor.
final class ComeBackSettlesTests: XCTestCase {
    private let quiet = WorldFrameDeviation(positionMeters: 0.004, yawDegrees: 0.05)
    private let loud = WorldFrameDeviation(positionMeters: 0.031, yawDegrees: 0.22)

    // MARK: - A. Settle before checking

    func testTheConstantsOfTheSettle() {
        XCTAssertEqual(PoseSettling.settleSeconds, 2.0)
        XCTAssertEqual(PoseSettling.quietCorrectionMeters, 0.01)
        XCTAssertEqual(PoseSettling.quietCorrectionDegrees, 0.1)
        XCTAssertEqual(PoseSettling.longestWaitSeconds, 10)
    }

    func testThePoseIsSettledAfterTwoSecondsOfNormalTracking() {
        var settling = PoseSettling()
        settling.trackingObserved(.normal, at: 10)
        XCTAssertFalse(settling.isSettled(at: 11.9))
        XCTAssertTrue(settling.isSettled(at: 12.0))
    }

    func testNothingIsSettledBeforeTrackingWasSeenNormal() {
        var settling = PoseSettling()
        XCTAssertFalse(settling.isSettled(at: 100))
        settling.trackingObserved(.relocalizing, at: 10)
        XCTAssertFalse(settling.isSettled(at: 100))
    }

    func testTrackingThatIsNotNormalStartsTheWaitAgain() {
        var settling = PoseSettling()
        settling.trackingObserved(.normal, at: 10)
        settling.trackingObserved(.insufficientFeatures, at: 11)
        settling.trackingObserved(.normal, at: 11.5)
        XCTAssertFalse(settling.isSettled(at: 13.0))
        XCTAssertTrue(settling.isSettled(at: 13.5))
    }

    func testACorrectionAboveOneCentimeterOrATenthOfADegreeStartsTheWaitAgain() {
        var settling = PoseSettling()
        settling.trackingObserved(.normal, at: 10)
        settling.originCorrected(by: loud, at: 11)
        XCTAssertFalse(settling.isSettled(at: 12.5), "the correction of the field log, 3 cm and 0.22 degrees")
        XCTAssertTrue(settling.isSettled(at: 13))

        settling.originCorrected(by: WorldFrameDeviation(positionMeters: 0.005, yawDegrees: 0.15), at: 14)
        XCTAssertFalse(settling.isSettled(at: 15), "the turn alone is above the quiet limit")
        settling.originCorrected(by: WorldFrameDeviation(positionMeters: 0.02, yawDegrees: 0.0), at: 16)
        XCTAssertFalse(settling.isSettled(at: 17), "the shift alone is above the quiet limit")
    }

    func testAQuietCorrectionDoesNotStartTheWaitAgain() {
        var settling = PoseSettling()
        settling.trackingObserved(.normal, at: 10)
        settling.originCorrected(by: quiet, at: 11)
        settling.originCorrected(by: WorldFrameDeviation(positionMeters: 0.01, yawDegrees: 0.1), at: 11.5)
        XCTAssertTrue(settling.isSettled(at: 12), "the limits themselves are quiet")
    }

    func testADisturbanceStartsTheWaitAgain() {
        var settling = PoseSettling()
        settling.trackingObserved(.normal, at: 10)
        settling.disturbed(at: 11)
        XCTAssertFalse(settling.isSettled(at: 12.9))
        XCTAssertTrue(settling.isSettled(at: 13))
        XCTAssertEqual(settling.steadySeconds(at: 13), 2)
    }

    func testADisturbanceWhileTrackingIsNotNormalLeavesNothingToCountFrom() {
        var settling = PoseSettling()
        settling.trackingObserved(.relocalizing, at: 10)
        settling.disturbed(at: 11)
        XCTAssertNil(settling.steadySeconds(at: 12))
        settling.trackingObserved(.normal, at: 12)
        XCTAssertTrue(settling.isSettled(at: 14))
    }

    func testTheCheckWaitedToSettleBeforeItsFirstSample() {
        var attempt = FrameVerificationAttempt(at: 100, stamp: FrameStamp(scanGeneration: 1, verificationEpoch: 0, disturbance: 0))
        attempt.waitedToSettle(until: 102)
        XCTAssertEqual(attempt.startedAt, 102, "the wait is not time of the attempt")
        XCTAssertEqual(attempt.firstStartedAt, 100, "the longest attempt counts from the start")
        attempt.add(DepthSampleBatch(status: .sampled, samples: [ScanAlignmentSample(position: SIMD3(0, 0, 1), normal: SIMD3(0, 0, -1))]), at: 103, stamp: attempt.stamp)
        attempt.waitedToSettle(until: 105)
        XCTAssertEqual(attempt.startedAt, 102, "with samples in hand the clock stays")
    }

    // MARK: - B. Check again quietly

    func testTheQuietRetriesNeverUseUpTheLastAttempt() {
        XCTAssertEqual(PositionCheckSequence.quietRetries, 2)
        XCTAssertEqual(PositionCheckSequence.quietChecks, WorldFrameConstants.maximumVerificationAttempts - 1)
        XCTAssertLessThan(PositionCheckSequence.quietChecks, WorldFrameConstants.maximumVerificationAttempts, "Try again is offered once before placing closes for the visit")
    }

    /// Task 108: the sequence as it was while the check took no samples before the pose had settled
    /// (`samplesWhileSettling: false`); today the check samples while it settles (`PositionCheckWhileSettlingTests`).
    func testTheSequenceOfTheFieldLog() {
        // Found, not yet steady: settle first.
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 0, lastOutcome: nil, samplesWhileSettling: false), .settle)
        // Steady: the first check.
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: nil), .check)
        // It failed: settle again, then check again quietly. No Try again yet.
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 1, lastOutcome: .failed, samplesWhileSettling: false), .settle)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 1, lastOutcome: .failed), .check)
        // The second check passed: done.
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 2, lastOutcome: .passed), .done)
    }

    func testAfterTheQuietChecksTheScreenOffersTryAgain() {
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 2, lastOutcome: .failed), .offerTryAgain)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 2, lastOutcome: .failed), .offerTryAgain, "no settle for a check that will not run")
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 1, lastOutcome: .correctionTakenBack), .check, "a correction that was taken back is a failed check")
    }

    func testACheckThatCouldNotRunIsNotRepeatedQuietly() {
        // No depth in any frame: looking around does not help, and the attempt did not count.
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: .couldNotRun), .offerTryAgain)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: .brokenOff), .offerTryAgain)
    }

    func testNothingRunsBeforeTheRoomIsFound() {
        XCTAssertEqual(PositionCheckSequence.step(found: false, settled: true, checksRun: 0, lastOutcome: nil), .findTheRoom)
    }

    func testAPassedCheckIsDoneWhateverElse() {
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: false, checksRun: 0, lastOutcome: .passed), .done)
    }

    // MARK: - C. One line of status

    func testTheStatusLines() {
        XCTAssertEqual(WorldFrameTexts.findingTheRoom, "Finding the room")
        XCTAssertEqual(WorldFrameTexts.checkingTheWalls, "Checking the walls")
        XCTAssertEqual(WorldFrameTexts.lookAroundSlowly, "Look around slowly")
        XCTAssertEqual(WorldFrameTexts.verifyingMessage, WorldFrameTexts.checkingTheWalls)
        XCTAssertEqual(WorldFrameTexts.verifyingMessage(asking: nil), WorldFrameTexts.checkingTheWalls)
        XCTAssertEqual(WorldFrameTexts.verifyingMessage(asking: .toLookAround), WorldFrameTexts.lookAroundSlowly)
        XCTAssertEqual(WorldFrameTexts.verifyingMessage(asking: .forTheFloor), WorldFrameTexts.pointAtTheFloor)
        XCTAssertTrue(RoomFindingTexts.lookAround.hasPrefix(WorldFrameTexts.findingTheRoom), "the line while ARKit looks begins with the status")
    }

    func testTheStatusLinesArePlain() {
        let lines = [WorldFrameTexts.findingTheRoom, WorldFrameTexts.checkingTheWalls, WorldFrameTexts.lookAroundSlowly, WorldFrameTexts.pointAtTheFloor, RoomFindingTexts.lookAround]
        for line in lines {
            let lowered = line.lowercased()
            for word in ["tracking", "frame", "relocaliz", "coordinate", "features", "\u{2014}", "!"] {
                XCTAssertFalse(lowered.contains(word), "\"\(word)\" in: \(line)")
            }
            XCTAssertNil(line.unicodeScalars.first(where: { CharacterSet.decimalDigits.contains($0) }), "no numbers in: \(line)")
        }
    }

    func testTheStatusLinesAreInTheTableOfMessages() {
        XCTAssertTrue(AppMessage.annotateFindingThePlace.texts.contains(WorldFrameTexts.checkingTheWalls))
        XCTAssertTrue(AppMessage.annotateFindingThePlace.texts.contains(WorldFrameTexts.lookAroundSlowly))
        XCTAssertTrue(AppMessage.annotateFindingThePlace.texts.contains(WorldFrameTexts.pointAtTheFloor))
        XCTAssertTrue(AppMessage.annotateFindingTheRoom.texts.contains(RoomFindingTexts.lookAround))
    }

    // MARK: - D. A better map

    func testTheMappingStatusesAreOrdered() {
        XCTAssertLessThan(WorldMappingStatus.notAvailable, .limited)
        XCTAssertLessThan(WorldMappingStatus.limited, .extending)
        XCTAssertLessThan(WorldMappingStatus.extending, .mapped)
    }

    func testTheEndOfAScanAlwaysSavesTheMap() {
        for status in WorldMappingStatus.allCases {
            XCTAssertTrue(WorldMapSaveRule.decision(at: .endOfScan, session: .scan, frame: .held, kept: nil, now: status).saves, status.rawValue)
            XCTAssertTrue(WorldMapSaveRule.decision(at: .endOfScan, session: .scan, frame: .held, kept: .mapped, now: status).saves, "a new scan replaces the map whatever it was: \(status.rawValue)")
        }
    }

    func testTheMapIsSavedAgainWhenTheStatusImproves() {
        XCTAssertTrue(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: .extending, now: .mapped).saves, "the case of the field log")
        XCTAssertFalse(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: .extending, now: .extending).saves)
        XCTAssertFalse(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: .mapped, now: .extending).saves, "a worse map never replaces a better one")
        XCTAssertFalse(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: .mapped, now: .mapped).saves)
        XCTAssertTrue(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: nil, now: .limited).saves, "without a record the kept map counts as not available")
        XCTAssertFalse(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: nil, now: .notAvailable).saves)
    }

    func testWhenTheCameraScreenClosesTheMapIsSavedWhenItIsAsGoodAsTheKeptOne() {
        XCTAssertTrue(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: .extending, now: .extending).saves, "the newer map of the same status has seen more of the room")
        XCTAssertTrue(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: .extending, now: .mapped).saves)
        XCTAssertFalse(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: .mapped, now: .extending).saves)
        XCTAssertFalse(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: .limited, now: .notAvailable).saves)
        XCTAssertFalse(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: nil, now: .notAvailable).saves, "nothing is known of a map without a status")
        XCTAssertTrue(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: nil, now: .limited).saves)
    }

    func testTheDecisionSaysWhetherTheMapIsGoodForComingBack() {
        XCTAssertTrue(WorldMapSaveRule.decision(at: .cameraScreenClosed, session: .scan, frame: .held, kept: .extending, now: .mapped).isGoodForComingBack)
        XCTAssertFalse(WorldMapSaveRule.decision(at: .statusImproved, session: .scan, frame: .held, kept: nil, now: .limited).isGoodForComingBack)
    }

    func testTheRecordKeepsWhenAndWhyTheMapWasKept() throws {
        let room = UUID()
        let savedAt = Date(timeIntervalSince1970: 1_760_000_000)
        let record = WorldMapRecord(
            roomID: room, savedAt: savedAt, mappingStatus: .mapped, bytes: 4_000_000, anchorCount: 2,
            includesTheMarker: true, secondsToGetTheMap: 0.02, savedOn: .statusImproved
        )
        let data = try JSONCoding.encoder().encode(record)
        let decoded = try JSONCoding.decoder().decode(WorldMapRecord.self, from: data)
        XCTAssertEqual(decoded, record)
        XCTAssertEqual(decoded.savedOn, .statusImproved)
        XCTAssertEqual(decoded.savedAt, savedAt)
        XCTAssertTrue(record.recordLine.contains("savedOn=statusImproved"), record.recordLine)
        XCTAssertTrue(record.recordLine.contains("status=mapped"), record.recordLine)
    }

    func testARecordOfAnEarlierBuildReadsAsSavedAtTheEndOfTheScan() throws {
        let json = """
        {"schemaVersion":1,"roomID":"\(UUID().uuidString)","savedAt":"2026-10-15T14:46:20Z","mappingStatus":"extending",
         "bytes":3948629,"anchorCount":2,"includesTheMarker":true,"secondsToGetTheMap":0.02}
        """
        let decoded = try JSONCoding.decoder().decode(WorldMapRecord.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.savedOn, .endOfScan)
        XCTAssertEqual(decoded.mappingStatus, .extending)
    }

    // MARK: - E. The true floor

    private func passed(floorChange: Double?, judged: Bool = true, agreeingCount: Int = 239) -> ScanAlignmentResult {
        ScanAlignmentResult(
            sampleCount: 380, agreeingCount: agreeingCount, ignoredSampleCount: 0, medianDistanceMeters: 0.04, verdict: .aligned,
            floorSampleCount: 37, floorOffsetMeters: floorChange.map { abs($0) + 0.038 }, floorWasJudged: judged,
            floorFoundMeters: floorChange.map { $0 + 0.038 }, floorChangeSinceScanMeters: floorChange, wallDirectionCount: 2, ruleVersion: 2
        )
    }

    func testTheConstantsOfTheShift() {
        XCTAssertEqual(TrueFloorShift.smallestMeters, 0.01)
        XCTAssertEqual(TrueFloorShift.largestMeters, 0.10)
    }

    func testTheShiftIsTheChangeOfTheFloorSinceTheScan() {
        // The field log: the floor read 0.038 m over the model's floor at the scan and 0.055 m on
        // the come back (0.017 m apart; the test rounds it up to 0.018), so the frame reads everything that much low. Drawn things go up by that.
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.018)), 0.018)
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: -0.03)), -0.03, "down when the floor reads lower than at the scan")
    }

    func testNothingIsShiftedBelowOneCentimeter() {
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.009)), 0)
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.0)), 0)
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.01)), 0.01, "one centimeter is shifted")
    }

    func testNothingIsShiftedAboveTenCentimeters() {
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.101)), 0)
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: -0.15)), 0)
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.10)), 0.10, "ten centimeters is shifted")
    }

    func testNothingIsShiftedWithoutAgreeingWalls() {
        var failed = passed(floorChange: 0.03)
        failed.verdict = .suspect
        failed.reason = .wallsDoNotMatch
        failed.findingKind = .serious
        XCTAssertNil(TrueFloorShift.shift(after: failed))
    }

    func testACheckThatDidNotJudgeTheFloorSaysNothingAboutIt() {
        XCTAssertNil(TrueFloorShift.shift(after: passed(floorChange: nil)), "no comparison with the scan")
        XCTAssertNil(TrueFloorShift.shift(after: passed(floorChange: 0.03, judged: false)))
    }

    func testTheShiftInForceStaysWhenACheckSaysNothingAndGoesWhenOneSaysNo() {
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: nil), inForce: 0.02), 0.02)
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.004), inForce: 0.02), 0, "the floor agrees now")
        XCTAssertEqual(TrueFloorShift.shift(after: passed(floorChange: 0.03), inForce: 0.02), 0.03)
    }

    func testTheAccuracyNoteSaysSo() {
        let text = ScanAccuracyNotes.exportReadmeSection()
        // Task 118 (audit S6): the median of the visit's checks, from 1.5 cm.
        XCTAssertTrue(text.contains("between 1.5 and 10 cm"), text)
        XCTAssertTrue(text.contains("shifted up or down by that difference"), text)
    }
}
