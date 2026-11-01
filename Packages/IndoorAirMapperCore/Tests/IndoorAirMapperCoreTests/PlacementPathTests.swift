import XCTest
@testable import IndoorAirMapperCore

/// Build 78: the ways a person's placement can fail (docs/AR-SESSION-RULES.md).
final class PlacementPathTests: XCTestCase {
    private func result(reason: ScanAlignmentReason?, directions: Int) -> ScanAlignmentResult {
        var result = ScanAlignmentCheck.evaluate(samples: [], geometry: RoomGeometry(source: .fixture, capturedAt: Date()))
        result.verdict = reason == nil ? .aligned : .suspect
        result.reason = reason
        result.wallDirectionCount = directions
        result.findingKind = nil
        return result
    }

    // MARK: A check that saw too little

    func testACheckThatSawOneDirectionOfWallsSaysNothingAboutTheFrame() {
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result(reason: .wallsDoNotMatch, directions: 1)), .sawTooLittle)
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result(reason: .wallsDoNotMatch, directions: 0)), .sawTooLittle)
        for reason in [ScanAlignmentReason.tooFewWallSamples, .tooFewWallDirections, .tooFewFloorSamples] {
            XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result(reason: reason, directions: 3)), .sawTooLittle, reason.rawValue)
        }
    }

    func testWallsOfTwoDirectionsThatDisagreeAreARealFailure() {
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result(reason: .wallsDoNotMatch, directions: 2)), .failed)
    }

    func testAFloorThatMovedIsARealFailureWhateverWallsWereSeen() {
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result(reason: .floorHeightChanged, directions: 1)), .failed)
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: result(reason: .floorHeightDoesNotMatch, directions: 0)), .failed)
    }

    func testAFloorThatSeemsHigherMayBeADesk() {
        var higher = result(reason: .floorHeightChanged, directions: 1)
        higher.floorChangeSinceScanMeters = 0.7
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: higher), .sawTooLittle, "the lowest level in view is a desk top")
        higher.wallDirectionCount = 2
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: higher), .failed, "two directions of walls were in view")
        var lower = result(reason: .floorHeightChanged, directions: 1)
        lower.floorChangeSinceScanMeters = -0.46
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 10, result: lower), .failed, "nothing real lies under the floor")
    }

    func testNoDepthStaysCouldNotRun() {
        XCTAssertEqual(FrameVerificationRules.outcome(ofAttemptThatEndedWith: .failed, framesWithDepth: 0, result: result(reason: .tooFewWallSamples, directions: 0)), .couldNotRun)
    }

    func testSeeingTooLittleUsesUpNoAttempt() {
        XCTAssertFalse(FrameVerificationOutcome.sawTooLittle.countsAsAttempt)
    }

    func testTheSequenceStopsAfterSeeingTooLittle() {
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: .sawTooLittle), .offerTryAgain)
    }

    func testSeeingTooLittleSaysNothingAboutTheSavedMap() {
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .sawTooLittle, isFrameVerified: false))
    }

    // MARK: The check runs again by itself

    private func starts(waits: Bool = true, busy: Bool = false, normal: Bool = true, last: FrameVerificationOutcome? = nil, since: TimeInterval? = nil) -> Bool {
        PositionCheckAuto.shouldStart(waitsForCheck: waits, isBusy: busy, trackingIsNormal: normal, lastOutcome: last, secondsSinceLastCheckEnded: since)
    }

    func testAFrameThatBecameUnverifiedIsCheckedWithoutATap() {
        XCTAssertTrue(starts())
        XCTAssertTrue(starts(last: .passed, since: 100))
        XCTAssertTrue(starts(last: .brokenOff, since: 100))
    }

    func testNoCheckWhileNothingWaitsOrTheScreenIsBusyOrTheIPadIsUnsure() {
        XCTAssertFalse(starts(waits: false))
        XCTAssertFalse(starts(busy: true))
        XCTAssertFalse(starts(normal: false))
    }

    func testSeeingTooLittleIsTriedAgainAfterAPause() {
        XCTAssertFalse(starts(last: .sawTooLittle, since: PositionCheckAuto.secondsBetweenChecks - 1))
        XCTAssertTrue(starts(last: .sawTooLittle, since: PositionCheckAuto.secondsBetweenChecks))
    }

    func testARealFailureWaitsForThePerson() {
        XCTAssertFalse(starts(last: .failed, since: 1000), "a check that really failed uses up attempts")
        XCTAssertFalse(starts(last: .correctionTakenBack, since: 1000))
        XCTAssertFalse(starts(last: .couldNotRun, since: 1000), "without depth another check can't help")
    }

    // MARK: The aim

    func testAMomentWithoutASurfaceSaysNothing() {
        var watch = AimWatch()
        watch.observe(surfaceInAim: false, at: 10)
        XCTAssertNil(watch.line(at: 10))
        XCTAssertNil(watch.line(at: 10 + AimWatch.quietSeconds))
    }

    func testAnAimWithoutASurfaceSaysWhatToDo() {
        var watch = AimWatch()
        watch.observe(surfaceInAim: false, at: 10)
        watch.observe(surfaceInAim: false, at: 11)
        XCTAssertEqual(watch.line(at: 10 + AimWatch.quietSeconds + 0.1), AimWatch.noSurfaceLine)
    }

    func testAHitTakesTheLineAway() {
        var watch = AimWatch()
        watch.observe(surfaceInAim: false, at: 10)
        watch.observe(surfaceInAim: true, at: 20)
        XCTAssertNil(watch.line(at: 20))
        watch.observe(surfaceInAim: false, at: 21)
        XCTAssertNil(watch.line(at: 21.5), "the wait starts over")
    }

    func testAMissNeitherSendsThePersonCloserNorNamesASampler() throws {
        let text = try XCTUnwrap(PlacementError.raycastMissed.errorDescription)
        XCTAssertFalse(text.contains("Move closer"), "up close is why it can miss")
        XCTAssertFalse(text.contains("sampler"), "the CO2 sensor gets this too")
        XCTAssertTrue(text.contains("Step back"))
    }

    // MARK: Placing the CO2 sensor

    func testTheCO2SearchDoesNotCloseByItself() {
        for phase in [RoomFindingPhase.lookingAround, .notFoundYet, .notFound] {
            XCTAssertFalse(CO2PlacementRules.cannotPlace(isPreparing: false, isRoomActive: true, finding: phase, hasGivenUp: false), phase.rawValue)
        }
    }

    func testTheCO2SearchOffersTheWayBackToTheReading() {
        XCTAssertEqual(CO2PlacementRules.findingButtons(for: .lookingAround), [])
        XCTAssertEqual(CO2PlacementRules.findingButtons(for: .notFoundYet), [.keepLooking, .backToTheReading])
        XCTAssertEqual(CO2PlacementRules.findingButtons(for: .notFound), [.backToTheReading])
        XCTAssertEqual(CO2PlacementRules.findingButtons(for: .found), [])
    }

    func testTheCO2SearchHasItsOwnWords() {
        XCTAssertEqual(CO2PlacementRules.findingLine(for: .lookingAround), RoomFindingTexts.lookAround)
        XCTAssertEqual(CO2PlacementRules.findingLine(for: .notFoundYet), RoomFindingTexts.sensorNotFoundYet)
        XCTAssertEqual(CO2PlacementRules.findingLine(for: .notFound), RoomFindingTexts.sensorNotFound)
        XCTAssertNil(CO2PlacementRules.findingLine(for: .found))
        XCTAssertFalse(RoomFindingTexts.sensorNotFoundYet.contains("Review in 3D"), "that way leaves the reading")
    }

    func testTheCameraIsOfferedOnlyWhereItCanPlace() {
        let room = UUID()
        XCTAssertTrue(CO2PlacementRules.canPlaceWithCamera(activeRoomID: room, roomID: room, canComeBack: false))
        XCTAssertTrue(CO2PlacementRules.canPlaceWithCamera(activeRoomID: nil, roomID: room, canComeBack: true))
        XCTAssertFalse(CO2PlacementRules.canPlaceWithCamera(activeRoomID: nil, roomID: room, canComeBack: false), "a model without a map can't be found again")
        XCTAssertFalse(CO2PlacementRules.canPlaceWithCamera(activeRoomID: UUID(), roomID: room, canComeBack: false))
    }

    func testTheOffButtonSaysWhyInTheFooter() {
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: true), CO2SessionText.placeFooter)
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: false), CO2SessionText.placeNeedsScan)
        XCTAssertTrue(CO2SessionText.placeNeedsScan.contains("Scan"))
    }

    func testTheToolsStayAwayWhilePlacingTheSensor() {
        XCTAssertFalse(AnnotateToolbarPolicy.showsTools(isPlacingCO2Sensor: true))
        XCTAssertTrue(AnnotateToolbarPolicy.showsTools(isPlacingCO2Sensor: false))
    }

    // MARK: A rescan and the sensor's place

    private func session(position: CodableVector3?) -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: "Aranet4 1", purpose: .spotReading, startedAt: Date(), placement: CO2SensorPlacement(position: position, heightMeters: nil), notes: "")
    }

    func testAPlacedSensorKeepsTheRoomFromBeingScannedAgainInPlace() {
        let annotations = RoomAnnotations(roomID: UUID())
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: annotations))
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: annotations, co2Sessions: [session(position: nil)]))
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: annotations, co2Sessions: [session(position: CodableVector3(x: 1, y: 0, z: 2))]))
    }

    // MARK: A weak map at the end of a scan

    func testAWeakMapAsksForALookWhileTheCompletionScreenCanStillImproveIt() {
        for status in [WorldMappingStatus.notAvailable, .limited] {
            XCTAssertEqual(WorldMapCaptureHint.completionLine(kept: status, frameIsHeld: true), WorldMapCaptureHint.completionText, status.rawValue)
            XCTAssertNil(WorldMapCaptureHint.completionLine(kept: status, frameIsHeld: false), "only a held frame saves a better map")
        }
    }

    func testAGoodMapOrNoMapSaysNothing() {
        XCTAssertNil(WorldMapCaptureHint.completionLine(kept: .extending, frameIsHeld: true))
        XCTAssertNil(WorldMapCaptureHint.completionLine(kept: .mapped, frameIsHeld: true))
        XCTAssertNil(WorldMapCaptureHint.completionLine(kept: nil, frameIsHeld: true))
    }

    // MARK: Words

    func testGivingUpSaysTheTruthAboutAnotherVisit() {
        XCTAssertFalse(WorldFrameTexts.givenUpMessage.contains("anymore"), "closing and opening the camera starts afresh")
        XCTAssertTrue(WorldFrameTexts.givenUpMessage.contains("open the camera again"))
    }

    func testTheNewTextsKeepTheOwnersWordRules() {
        let texts = [
            AimWatch.noSurfaceLine, RoomFindingTexts.sensorNotFoundYet, RoomFindingTexts.sensorNotFound, CO2SessionText.placeNeedsScan,
            WorldMapCaptureHint.completionText, WorldFrameTexts.givenUpMessage, PlacementError.raycastMissed.errorDescription ?? "",
            RoomFindingButton.backToTheReading.title,
        ]
        for text in texts {
            for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}", "please", "!"] {
                XCTAssertFalse(text.lowercased().contains(word), "\(word) in: \(text)")
            }
        }
        let all = AppMessage.allCases.flatMap(\.texts)
        for text in texts where text != RoomFindingButton.backToTheReading.title {
            XCTAssertTrue(all.contains(text), "every user text is an AppMessage: \(text)")
        }
    }
}
