import XCTest
@testable import IndoorAirMapperCore

/// Task 120: the placement flow audit of build 100 (audit-placement-flow.md), M3, S1 to S8, S10, S11 and the minors.
final class PlacementFlowAuditTests: XCTestCase {
    private let forbidden = ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}", "please", "!"]

    private func assertCalm(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        let table = Set(AppMessage.allCases.flatMap(\.texts))
        for text in texts {
            for word in forbidden {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)", file: file, line: line)
            }
            XCTAssertTrue(table.contains(text), "every user text is an AppMessage: \(text)", file: file, line: line)
        }
    }

    // MARK: - M3: the search's clock counts only time with the app open and the camera running

    func testTheSearchClockCountsOnlyLooksWithTheAppOpenAndTheCameraRunning() {
        var clock = RoomFindingClock()
        XCTAssertEqual(clock.look(sessionSeconds: 0, cameraRuns: true, appIsActive: true), 0)
        for step in 1...40 {
            clock.look(sessionSeconds: Double(step) * 0.25, cameraRuns: true, appIsActive: true)
        }
        XCTAssertEqual(clock.seconds, 10, accuracy: 1e-9)
        // A phone call: the app isn't active, the camera stops.
        for step in 41...100 {
            clock.look(sessionSeconds: Double(step) * 0.25, cameraRuns: false, appIsActive: false)
        }
        XCTAssertEqual(clock.seconds, 10, accuracy: 1e-9, "time in another app doesn't count")
        // The app is open again but the camera hasn't sent a picture yet.
        clock.look(sessionSeconds: 25.25, cameraRuns: false, appIsActive: true)
        XCTAssertEqual(clock.seconds, 10, accuracy: 1e-9, "nor time before the camera runs again")
    }

    func testTheFirstLookAfterAWayOutCountsAtMostOneStep() {
        var clock = RoomFindingClock()
        for step in 0...20 {
            clock.look(sessionSeconds: Double(step) * 0.25, cameraRuns: true, appIsActive: true)
        }
        XCTAssertEqual(clock.seconds, 5, accuracy: 1e-9)
        // The app was suspended: no look ran for 3 minutes, and the first one after it sees the camera running again.
        clock.look(sessionSeconds: 185, cameraRuns: true, appIsActive: true)
        XCTAssertEqual(clock.seconds, 5 + RoomFindingClock.longestStepSeconds, accuracy: 1e-9)
        XCTAssertEqual(RoomFindingClock.longestStepSeconds, 1)
    }

    func testANewStartOfTheSearchStartsTheClockAgain() {
        var clock = RoomFindingClock()
        clock.look(sessionSeconds: 0, cameraRuns: true, appIsActive: true)
        clock.look(sessionSeconds: 0.5, cameraRuns: true, appIsActive: true)
        clock.look(sessionSeconds: 1, cameraRuns: true, appIsActive: true)
        XCTAssertEqual(clock.seconds, 1, accuracy: 1e-9)
        clock.look(sessionSeconds: 0.1, cameraRuns: true, appIsActive: true)
        XCTAssertEqual(clock.seconds, 0, "the session's seconds went back: Find the Room or the corners started anew")
    }

    func testAMatchAfter180SecondsStillOpensPlacing() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 180, isMatched: false)
        XCTAssertEqual(finding.phase, .notFound)
        finding.observe(secondsSinceStart: 240, isMatched: true)
        XCTAssertEqual(finding.phase, .found, "the search is never final: a late match opens placing")
        XCTAssertEqual(finding.foundAfterSeconds, 240)
    }

    func testAfter180SecondsKeepLookingAndTheWaysOutAreOffered() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 180, isMatched: false)
        XCTAssertEqual(finding.buttons, [.keepLooking, .openReview, .scanAgain])
        XCTAssertEqual(finding.line, "The iPad still hasn't found this room. Keep looking around, place in Review in 3D, or scan the room again.")
        XCTAssertEqual(CO2PlacementRules.findingButtons(for: .notFound), [.keepLooking, .backToTheReading])
        XCTAssertEqual(RoomFindingTexts.sensorNotFound, "The iPad still hasn't found this room. Keep looking around, or go back and start the reading without a place.")
        assertCalm([RoomFindingTexts.notFound, RoomFindingTexts.sensorNotFound])
    }

    func testKeepLookingAfter180SecondsAsksAgainTwoMinutesLater() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 180, isMatched: false)
        finding.keepLooking()
        XCTAssertEqual(finding.phase, .lookingAround)
        XCTAssertTrue(finding.showsProgress)
        finding.observe(secondsSinceStart: 299, isMatched: false)
        XCTAssertEqual(finding.phase, .lookingAround)
        finding.observe(secondsSinceStart: 300, isMatched: false)
        XCTAssertEqual(finding.phase, .notFound, "asked again after another \(RoomFinding.askAgainAfterSeconds) s")
        XCTAssertEqual(RoomFinding.askAgainAfterSeconds, 120)
    }

    // MARK: - S10: the line names the room

    func testTheSearchNamesTheRoom() {
        XCTAssertEqual(RoomFindingTexts.lookAround(roomName: "Bedroom 2"), "Finding Bedroom 2. Look around slowly, the way you did when you scanned it.")
        XCTAssertEqual(RoomFindingTexts.lookAround(roomName: "  "), RoomFindingTexts.lookAround, "a room with no name gets the plain line")
        XCTAssertEqual(RoomFindingTexts.lookAround(roomName: nil), RoomFindingTexts.lookAround)
        let finding = RoomFinding()
        XCTAssertEqual(finding.line(roomName: "Bedroom 2"), RoomFindingTexts.lookAround(roomName: "Bedroom 2"))
        XCTAssertEqual(CO2PlacementRules.findingLine(for: .lookingAround, roomName: "Bedroom 2"), RoomFindingTexts.lookAround(roomName: "Bedroom 2"))
        XCTAssertTrue(AppMessage.annotateFindingTheRoom.texts.contains(RoomFindingTexts.lookAround(roomName: "Bedroom 2")))
    }

    // MARK: - S1: one steady line during the check

    func testTheCheckLineHoldsAndNeverFlips() {
        var line = PositionCheckLine()
        // The requests of build 100's log, one every one to two seconds.
        let requests: [(TimeInterval, WorldFrameTexts.Request?)] = [
            (25.0, .forTheFloor), (26.2, nil), (27.5, .toLookAround), (28.4, nil), (29.9, .forTheFloor), (31.0, .toLookAround),
            (32.6, nil), (34.0, .forTheFloor), (35.8, .toLookAround), (37.1, nil), (38.7, .forTheFloor),
        ]
        var shown: [String?] = []
        for (time, request) in requests {
            let text = line.observe(isChecking: true, request: request, at: time)
            if shown.last != text { shown.append(text) }
        }
        XCTAssertEqual(shown, [WorldFrameTexts.pointAtTheFloor, PositionCheckLine.wallsAndFloor], "two lines in 13 s, not eight")
    }

    func testEachLineShowsForAtLeastTheHold() {
        var line = PositionCheckLine()
        XCTAssertNil(line.observe(isChecking: true, request: nil, at: 0), "the source's own line at first")
        XCTAssertNil(line.observe(isChecking: true, request: .toLookAround, at: 1), "too soon after the first line")
        XCTAssertEqual(line.observe(isChecking: true, request: nil, at: PositionCheckLine.holdSeconds), WorldFrameTexts.lookAroundSlowly,
                       "the walls were asked for: that's what the line says once the first has held")
        XCTAssertEqual(line.observe(isChecking: true, request: .forTheFloor, at: PositionCheckLine.holdSeconds + 0.5), WorldFrameTexts.lookAroundSlowly)
        XCTAssertEqual(line.observe(isChecking: true, request: nil, at: 2 * PositionCheckLine.holdSeconds + 0.1), PositionCheckLine.wallsAndFloor)
        XCTAssertEqual(PositionCheckLine.holdSeconds, 2.5)
    }

    func testWhileTheLineHoldsTheSourcesOwnRequestDoesntShowThrough() {
        XCTAssertEqual(PositionCheckLine.sourceLine(WorldFrameTexts.pointAtTheFloor), WorldFrameTexts.checkingTheWalls)
        XCTAssertEqual(PositionCheckLine.sourceLine(WorldFrameTexts.lookAroundSlowly), WorldFrameTexts.checkingTheWalls)
        XCTAssertEqual(PositionCheckLine.sourceLine(WorldFrameTexts.checkingTheWalls), WorldFrameTexts.checkingTheWalls)
        XCTAssertEqual(PositionCheckLine.sourceLine("Checking the iPad's position"), "Checking the iPad's position")
    }

    func testTheCheckLineStartsAfreshWithTheNextCheck() {
        var line = PositionCheckLine()
        line.observe(isChecking: true, request: .forTheFloor, at: 0)
        XCTAssertNil(line.observe(isChecking: false, request: nil, at: 1))
        XCTAssertNil(line.observe(isChecking: true, request: nil, at: 2))
        XCTAssertEqual(line.observe(isChecking: true, request: .toLookAround, at: 2 + PositionCheckLine.holdSeconds), WorldFrameTexts.lookAroundSlowly)
        assertCalm([PositionCheckLine.wallsAndFloor])
    }

    // MARK: - S2: one line at a time

    func testOneStatusLineAtATime() {
        let frame = WorldFrameTexts.unverifiedMessage
        let lost = PositionSensingAdvice.placeLost
        XCTAssertEqual(AnnotateStatusLine.line(frameLine: frame, blockLine: nil, trackingLine: lost), frame, "the lost line stays out under a frame line")
        XCTAssertEqual(AnnotateStatusLine.line(frameLine: nil, blockLine: "Block", trackingLine: lost), "Block")
        XCTAssertEqual(AnnotateStatusLine.line(frameLine: nil, blockLine: nil, trackingLine: lost), PositionSensingAdvice.placeLostOnCamera)
        XCTAssertEqual(AnnotateStatusLine.line(frameLine: nil, blockLine: nil, trackingLine: PositionSensingAdvice.moveSlowly), PositionSensingAdvice.moveSlowly)
        XCTAssertNil(AnnotateStatusLine.line(frameLine: nil, blockLine: nil, trackingLine: nil))
        XCTAssertEqual(PositionSensingAdvice.placeLostOnCamera, "Point the iPad at a part of the room you scanned, so it can find its place again.")
        XCTAssertFalse(PositionSensingAdvice.placeLostOnCamera.lowercased().contains("lost"), "nothing is lost")
        assertCalm([PositionSensingAdvice.placeLostOnCamera])
    }

    // MARK: - S3: the CO2 panel's line says what is happening

    func testNoPanelLineWhileTheCheckRuns() {
        XCTAssertNil(CO2PlacingHint.hint(isPositionChecked: false, guideHint: CO2GuideText.findingSpot, stage: .far, greenIsShown: false))
        XCTAssertNil(CO2PlacingHint.hint(isPositionChecked: false, guideHint: nil, stage: nil, greenIsShown: false))
    }

    func testFindingTheBestSpotOnlyWhileTheSpotsAreWorkedOut() {
        XCTAssertEqual(CO2PlacingHint.hint(isPositionChecked: true, guideHint: nil, stage: nil, greenIsShown: false), CO2GuideText.findingSpot)
        XCTAssertEqual(CO2PlacingHint.hint(isPositionChecked: true, guideHint: CO2GuideText.findingSpot, stage: .far, greenIsShown: false),
                       CO2PlacingHint.followThePin)
        for stage in [CO2GuidePhase.Stage.close, .onGreen, .offGreen] {
            XCTAssertEqual(CO2PlacingHint.hint(isPositionChecked: true, guideHint: CO2GuideText.findingSpot, stage: stage, greenIsShown: false),
                           CO2PlacingHint.holdOverTheTable)
        }
        XCTAssertEqual(CO2PlacingHint.hint(isPositionChecked: true, guideHint: CO2GuideText.goToSpot, stage: .far, greenIsShown: true), CO2GuideText.goToSpot)
        XCTAssertEqual(CO2PlacingHint.followThePin, "Go to the green pin")
        XCTAssertEqual(CO2PlacingHint.holdOverTheTable, "Hold the iPad over the table for a moment")
        assertCalm([CO2PlacingHint.followThePin, CO2PlacingHint.holdOverTheTable])
    }

    // MARK: - S4: no Open Review in 3D while placing the CO2 sensor

    func testTooFewCornersOffersTheWayBackToTheReadingWhilePlacingTheSensor() {
        let phase = CornerLineUpPhase.refused(.roomHasTooFewCorners)
        XCTAssertEqual(phase.buttons(placingCO2Sensor: true), [.findTheRoom, .backToTheReading])
        XCTAssertEqual(phase.buttons(placingCO2Sensor: false), [.findTheRoom, .openReview])
        XCTAssertFalse(phase.line(placingCO2Sensor: true).contains("Review in 3D"))
        XCTAssertEqual(phase.line(placingCO2Sensor: true), CornerLineUpTexts.sensorTooFewCorners)
        XCTAssertEqual(phase.line(placingCO2Sensor: false), phase.line)
        XCTAssertEqual(CornerLineUpButton.backToTheReading.title, "Back to the Reading")
        for other in [CornerLineUpPhase.firstCorner, .liningUp, .checkFailed, .refused(.doesNotFit)] {
            XCTAssertEqual(other.buttons(placingCO2Sensor: true), other.buttons)
            XCTAssertEqual(other.line(placingCO2Sensor: true), other.line)
        }
        assertCalm([CornerLineUpTexts.sensorTooFewCorners])
    }

    // MARK: - S5 and S6: the CO2 texts agree

    func testTheSavedLineSaysTheSpotKeepsFor24Hours() {
        XCTAssertEqual(CO2ScanEndOffer.placedLine, "The CO2 sensor's spot is saved for 24 hours, for a reading you start in that time.")
        XCTAssertEqual(CO2SensorSpotFromTheScan.usableSeconds, 24 * 3600, "the line matches the rule")
    }

    func testTheFooterGivesTheStepsInTheGuidesOrder() {
        XCTAssertEqual(CO2SessionText.placeFooter, "Tap Place with the Camera to see the best spot, set the sensor there, then tap Place Here (or choose Not Placed).")
    }

    // MARK: - S7: a dim room

    func testADimRoomGetsOneCalmSuggestion() {
        var watch = DimLightWatch()
        XCTAssertFalse(watch.observe(lumens: 120, isWaiting: true, at: 0))
        XCTAssertFalse(watch.observe(lumens: 120, isWaiting: true, at: 1.9), "a moment of dark says nothing")
        XCTAssertTrue(watch.observe(lumens: 140, isWaiting: true, at: 2))
        XCTAssertTrue(watch.observe(lumens: 400, isWaiting: true, at: 3), "it stays while the wait goes on")
        XCTAssertFalse(watch.observe(lumens: 900, isWaiting: false, at: 4), "gone once the room is found or the check ends")
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: true, at: 10))
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: true, at: 20), "said once a visit")
        XCTAssertEqual(DimLightWatch.text, "Turn on more lights if you can, so the iPad sees the room better.")
        XCTAssertEqual(AppMessage.annotateTurnOnLights.kind, .information)
        assertCalm([DimLightWatch.text])
    }

    func testABrightRoomOrNoReadingSaysNothing() {
        var watch = DimLightWatch()
        for second in 0..<30 {
            XCTAssertFalse(watch.observe(lumens: 1000, isWaiting: true, at: Double(second)))
            XCTAssertFalse(watch.observe(lumens: nil, isWaiting: true, at: Double(second) + 0.5))
        }
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: false, at: 40), "not while nothing is waited for")
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: false, at: 45))
    }

    func testTurningTheLightsOnTakesTheLineAway() {
        var watch = DimLightWatch()
        watch.observe(lumens: 100, isWaiting: true, at: 0)
        XCTAssertTrue(watch.observe(lumens: 100, isWaiting: true, at: 2.5))
        XCTAssertFalse(watch.observe(lumens: DimLightWatch.brightLumens, isWaiting: true, at: 3))
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: true, at: 10), "not again this visit")
    }

    // MARK: - S8: a mark where each corner was tapped

    func testTheTappedCornersAreMarkedUntilTheRoomIsSetOrTheTapsAreRefused() {
        let first = SIMD3<Float>(0, 0, 0)
        let second = SIMD3<Float>(3, 0, 1)
        XCTAssertEqual(CornerTapMarks.shown(phase: .firstCorner, first: nil, second: nil), [])
        XCTAssertEqual(CornerTapMarks.shown(phase: .secondCorner, first: first, second: nil), [first])
        XCTAssertEqual(CornerTapMarks.shown(phase: .liningUp, first: first, second: second), [first, second])
        XCTAssertEqual(CornerTapMarks.shown(phase: .refused(.noCornersFit), first: first, second: second), [])
        XCTAssertEqual(CornerTapMarks.shown(phase: .checkFailed, first: first, second: second), [])
        XCTAssertEqual(CornerTapMarks.shown(phase: .gettingReady, first: nil, second: nil), [])
    }

    // MARK: - S11: no aim line in CO2 mode where it doesn't matter

    func testTheAimIsWatchedInCO2ModeOnlyUpCloseAndOffTheSpot() {
        XCTAssertTrue(AimWatch.watches(isPlacingCO2Sensor: false, guideJudgesTheAim: false, sensorStandsOnTheSpot: false), "placing a sampler or a vent")
        XCTAssertFalse(AimWatch.watches(isPlacingCO2Sensor: true, guideJudgesTheAim: false, sensorStandsOnTheSpot: false), "far away the arrows lead")
        XCTAssertFalse(AimWatch.watches(isPlacingCO2Sensor: true, guideJudgesTheAim: true, sensorStandsOnTheSpot: true), "Place Here works without an aim")
        XCTAssertTrue(AimWatch.watches(isPlacingCO2Sensor: true, guideJudgesTheAim: true, sensorStandsOnTheSpot: false))
    }

    // MARK: - Minors

    func testM1TheNoTopLineNamesTheTable() {
        XCTAssertEqual(CO2GuideText.aimAtTheTop, "Aim at the table the sensor is on")
    }

    func testM3TheCO2ScreenKeepsOnlyWhatIsAboutTheSensor() {
        XCTAssertFalse(AnnotateToolbarPolicy.showsDoneAndCounts(isPlacingCO2Sensor: true, panelShows: true), "Cancel in the panel closes it")
        XCTAssertTrue(AnnotateToolbarPolicy.showsDoneAndCounts(isPlacingCO2Sensor: true, panelShows: false), "Done is the way out while there's no panel")
        XCTAssertTrue(AnnotateToolbarPolicy.showsDoneAndCounts(isPlacingCO2Sensor: false, panelShows: true))
    }

    func testM7AComeBackThatGaveUpOffersToFindTheRoomAgain() {
        XCTAssertTrue(ComeBackGivenUp.offersFindTheRoomAgain(hasGivenUp: true, cameBackFromTheSavedMap: true, isPlacingCO2Sensor: false))
        XCTAssertFalse(ComeBackGivenUp.offersFindTheRoomAgain(hasGivenUp: true, cameBackFromTheSavedMap: false, isPlacingCO2Sensor: false),
                       "right after a scan there's no saved map to find the room with")
        XCTAssertFalse(ComeBackGivenUp.offersFindTheRoomAgain(hasGivenUp: false, cameBackFromTheSavedMap: true, isPlacingCO2Sensor: false))
        XCTAssertFalse(ComeBackGivenUp.offersFindTheRoomAgain(hasGivenUp: true, cameBackFromTheSavedMap: true, isPlacingCO2Sensor: true),
                       "the CO2 sheet takes over")
        XCTAssertEqual(ComeBackGivenUp.buttonTitle, "Find the Room Again")
        XCTAssertEqual(ComeBackGivenUp.line, "The iPad couldn't confirm its place on this visit. Tap Find the Room Again, or place in Review in 3D.")
        XCTAssertEqual(ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true), ComeBackGivenUp.line)
        XCTAssertEqual(ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: false), WorldFrameTexts.givenUpMessage)
        XCTAssertEqual(ComeBackGivenUp.line(for: "Other", offersFindTheRoomAgain: true), "Other")
        assertCalm([ComeBackGivenUp.line, ComeBackGivenUp.buttonTitle])
    }

    func testM9TheSearchForSpotsIsALineInTheTable() {
        XCTAssertEqual(ReviewScreenText.lookingForGoodSpots, "Looking for good spots")
        assertCalm([ReviewScreenText.lookingForGoodSpots])
    }

    func testM8TheCameraScreenSaysWhatToDoWhenTheScanCantOpen() {
        XCTAssertEqual(AppWords.cameraNotAvailable, "Use Review in 3D to change samplers and vents, since the iPad couldn't open this room's saved scan.")
        XCTAssertFalse(AppWords.cameraNotAvailable.contains("right after scanning"))
    }
}
