import XCTest
@testable import IndoorAirMapperCore

/// Build 78: the ways a person's placement can fail (docs/AR-SESSION-RULES.md).
final class PlacementPathTests: XCTestCase {
    func testSeeingTooLittleUsesUpNoAttempt() {
        XCTAssertFalse(FrameVerificationOutcome.sawTooLittle.countsAsAttempt)
        XCTAssertFalse(FrameVerificationOutcome.sawTooLittleButItDisagrees.countsAsAttempt)
    }

    func testTheSequenceStopsAfterSeeingTooLittle() {
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: .sawTooLittle), .offerTryAgain)
        XCTAssertEqual(PositionCheckSequence.step(found: true, settled: true, checksRun: 0, lastOutcome: .sawTooLittleButItDisagrees), .offerTryAgain)
    }

    func testSeeingTooLittleSaysNothingAboutTheSavedMap() {
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .sawTooLittle, isFrameVerified: false))
        XCTAssertFalse(SavedMapAdvice.sequenceFailed(lastOutcome: .sawTooLittleButItDisagrees, isFrameVerified: false))
    }

    // MARK: The check runs again by itself

    private func starts(
        waits: Bool = true, busy: Bool = false, normal: Bool = true, last: FrameVerificationOutcome? = nil,
        since: TimeInterval? = nil, inARow: Int = 0, failed: Int = 0
    ) -> Bool {
        PositionCheckAuto.shouldStart(
            waitsForCheck: waits, isBusy: busy, trackingIsNormal: normal, lastOutcome: last,
            secondsSinceLastCheckEnded: since, automaticChecksInARow: inARow, failedAttempts: failed
        )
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

    /// Finding 1: each try starts with no samples, so a frame that's off gets a fresh chance to
    /// pass on a lucky glance. So the tries in a row are few, then a tap decides.
    func testAutomaticTriesInARowAreCapped() {
        let cap = PositionCheckAuto.mostChecksInARowWithoutATap
        XCTAssertLessThanOrEqual(cap, 3)
        XCTAssertTrue(starts(last: .sawTooLittle, since: 100, inARow: cap - 1))
        XCTAssertFalse(starts(last: .sawTooLittle, since: 100, inARow: cap))
        XCTAssertFalse(starts(last: .sawTooLittle, since: 10_000, inARow: cap + 1), "time doesn't bring it back")
    }

    /// Finding 1: a surface that disagrees is a reason to wait for the person.
    func testNoAutomaticTryOnceACheckSawASurfaceThatDisagrees() {
        XCTAssertFalse(starts(last: .sawTooLittleButItDisagrees, since: 1000))
    }

    /// Finding 3: once an attempt is gone the rest are the person's.
    func testAfterAFailedAttemptTheCheckWaitsForATapWhateverCameLast() {
        XCTAssertFalse(starts(last: .sawTooLittle, since: 1000, failed: 1))
        XCTAssertFalse(starts(last: .brokenOff, since: 1000, failed: 1))
        XCTAssertFalse(starts(last: .passed, since: 1000, failed: 2))
    }

    /// Finding 6: Try Again shows only when nothing is about to start by itself.
    func testTryAgainDoesNotBlinkDuringThePause() {
        func due(last: FrameVerificationOutcome?, normal: Bool = true, inARow: Int = 0, failed: Int = 0) -> Bool {
            PositionCheckAuto.startsByItselfSoon(
                waitsForCheck: true, trackingIsNormal: normal, lastOutcome: last, automaticChecksInARow: inARow, failedAttempts: failed
            )
        }
        XCTAssertTrue(due(last: .sawTooLittle), "the pause: a check comes by itself")
        XCTAssertFalse(due(last: .sawTooLittle, inARow: PositionCheckAuto.mostChecksInARowWithoutATap), "the cap: the button stays")
        XCTAssertFalse(due(last: .sawTooLittleButItDisagrees))
        XCTAssertFalse(due(last: .failed))
        XCTAssertFalse(due(last: .sawTooLittle, failed: 1))
        XCTAssertFalse(due(last: .sawTooLittle, normal: false), "nothing comes while the iPad is unsure")
    }

    // MARK: The person's one Try Again (finding 3)

    /// How a sequence counts what went before, as `RoomSessionController.confirmPosition` does.
    private func run(_ outcomes: inout [FrameVerificationOutcome], on machine: inout WorldFrameStateMachine, time: inout TimeInterval) -> PositionCheckSequence.Step {
        var checksRun = PositionCheckSequence.checksCounted(failedAttempts: machine.failedVerifications)
        var last: FrameVerificationOutcome?
        while true {
            let step = PositionCheckSequence.step(found: true, settled: true, checksRun: checksRun, lastOutcome: last)
            guard step == .check, !machine.hasGivenUp, !outcomes.isEmpty else { return step }
            let outcome = outcomes.removeFirst()
            time += 1
            last = outcome
            if outcome.countsAsAttempt {
                checksRun += 1
                machine.handle(.physicalVerification(passed: outcome == .passed, disturbance: nil), at: time)
            }
        }
    }

    private func unverifiedMachine() -> (WorldFrameStateMachine, TimeInterval) {
        var machine = WorldFrameStateMachine()
        let time: TimeInterval = 0
        machine.handle(.roomBegan, at: time)
        machine.handle(.positionCheckRequired, at: time)
        XCTAssertEqual(machine.state, .unverified)
        return (machine, time)
    }

    func testFailThenTooLittleLeavesThePersonTheirTryAgain() {
        var (machine, time) = unverifiedMachine()
        var outcomes: [FrameVerificationOutcome] = [.failed, .sawTooLittle, .failed, .failed]
        XCTAssertEqual(run(&outcomes, on: &machine, time: &time), .offerTryAgain)
        XCTAssertEqual(machine.failedVerifications, 1)
        XCTAssertFalse(machine.hasGivenUp)
        // The check doesn't start by itself after that, however long the person waits.
        XCTAssertFalse(starts(last: .sawTooLittle, since: 1000, failed: machine.failedVerifications))
        // Their tap: one check, and after it they still have the last one.
        XCTAssertEqual(run(&outcomes, on: &machine, time: &time), .offerTryAgain)
        XCTAssertEqual(machine.failedVerifications, 2)
        XCTAssertFalse(machine.hasGivenUp, "the tap used one attempt")
        // Their last tap.
        _ = run(&outcomes, on: &machine, time: &time)
        XCTAssertTrue(machine.hasGivenUp)
    }

    func testAQuietSequenceNeverUsesUpTheLastAttempt() {
        var (machine, time) = unverifiedMachine()
        var outcomes: [FrameVerificationOutcome] = [.failed, .failed, .failed]
        XCTAssertEqual(run(&outcomes, on: &machine, time: &time), .offerTryAgain)
        XCTAssertFalse(machine.hasGivenUp)
        XCTAssertEqual(outcomes.count, 1, "the last one waits for the tap")
    }

    func testATapAlwaysRunsACheck() {
        for failed in 0...(WorldFrameConstants.maximumVerificationAttempts - 1) {
            XCTAssertEqual(
                PositionCheckSequence.step(found: true, settled: true, checksRun: PositionCheckSequence.checksCounted(failedAttempts: failed), lastOutcome: nil),
                .check, "\(failed) failed before"
            )
        }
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
        XCTAssertEqual(CO2PlacementRules.findingButtons(for: .notFound), [.keepLooking, .backToTheReading], "task 120: the search goes on")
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
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: true, hasRoomSize: true), CO2SessionText.placeFooter)
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: false, hasRoomSize: false), CO2SessionText.placeNeedsScan)
        XCTAssertEqual(CO2SessionText.placeFooter(canPlaceWithCamera: false, hasRoomSize: true), CO2SessionText.placeNeedsNewScan)
        XCTAssertTrue(CO2SessionText.placeNeedsNewScan.contains("new scan"), "true for a room with annotations too, whose scan is a new room")
        XCTAssertFalse(CO2SessionText.placeNeedsNewScan.hasPrefix("Scan this room first"))
    }

    func testTheToolsStayAwayWhilePlacingTheSensor() {
        XCTAssertFalse(AnnotateToolbarPolicy.showsTools(isPlacingCO2Sensor: true))
        XCTAssertTrue(AnnotateToolbarPolicy.showsTools(isPlacingCO2Sensor: false))
    }

    // MARK: A rescan and the sensor's place

    /// Finding 9: the offer on the camera screen asks the same rule as the scan flow.
    func testAPlacedSensorChangesTheOfferToANewRoom() {
        let offer = { (sessions: [CO2Session]) in
            SavedMapAdvice.offer(
                origin: .notKnown, failedSequences: 1, isFrameVerified: false, isConfirming: false, canScanFromHere: true,
                canRescanInPlace: ScanRules.canRescanInPlace(annotations: RoomAnnotations(roomID: UUID()), co2Sessions: sessions)
            )
        }
        XCTAssertEqual(offer([])?.buttonTitle, RoomFirstButtonRule.scanAgainTitle)
        XCTAssertNotEqual(offer([session(position: CodableVector3(x: 1, y: 0, z: 2))])?.buttonTitle, RoomFirstButtonRule.scanAgainTitle)
    }

    private func session(position: CodableVector3?) -> CO2Session {
        CO2Session(roomID: UUID(), sensorID: "Aranet4 1", purpose: .spotReading, startedAt: Date(), placement: CO2SensorPlacement(position: position, heightMeters: nil), notes: "")
    }

    func testAPlacedSensorKeepsTheRoomFromBeingScannedAgainInPlace() {
        let annotations = RoomAnnotations(roomID: UUID())
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: annotations))
        XCTAssertTrue(ScanRules.canRescanInPlace(annotations: annotations, co2Sessions: [session(position: nil)]))
        XCTAssertFalse(ScanRules.canRescanInPlace(annotations: annotations, co2Sessions: [session(position: CodableVector3(x: 1, y: 0, z: 2))]))
    }

    /// Finding 4: the scan flow relies on this: a file it can't read stops the scan, no file doesn't.
    func testASessionsFileThatCantBeReadIsAnError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(try CO2SessionsFile.load(from: folder), [])
        try Data("not a sessions file".utf8).write(to: folder.appendingPathComponent(CO2SessionsFile.fileName))
        XCTAssertThrowsError(try CO2SessionsFile.load(from: folder))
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
