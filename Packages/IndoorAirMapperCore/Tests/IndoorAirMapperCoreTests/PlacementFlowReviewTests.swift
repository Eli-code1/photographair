import XCTest
@testable import IndoorAirMapperCore

/// Task 120, the review's fixes (task-120-review.md).
final class PlacementFlowReviewTests: XCTestCase {
    private func assertInTheTable(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        let table = Set(AppMessage.allCases.flatMap(\.texts))
        for text in texts {
            XCTAssertTrue(table.contains(text), "every user text is an AppMessage: \(text)", file: file, line: line)
            for word in ["tracking", "frame", "coordinate", "relocaliz", "features", "\u{2014}", "please", "!"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)", file: file, line: line)
            }
        }
    }

    // MARK: - S1: the observed search value changes only with its phase

    func testLooksWithoutAPhaseChangeLeaveTheValueAsItWas() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 0.25, isMatched: false)
        let before = finding
        for step in 2...200 {
            finding.observe(secondsSinceStart: Double(step) * 0.25, isMatched: false)
            if finding.phase != before.phase { break }
            XCTAssertEqual(finding, before, "a look at \(Double(step) * 0.25) s changed nothing the screen shows")
        }
    }

    func testKeepLookingAfter180SecondsTakesTheSecondsFromTheModel() {
        var finding = RoomFinding()
        finding.observe(secondsSinceStart: 200, isMatched: false)
        XCTAssertEqual(finding.phase, .notFound)
        finding.keepLooking(atSeconds: 200)
        finding.observe(secondsSinceStart: 319, isMatched: false)
        XCTAssertEqual(finding.phase, .lookingAround)
        finding.observe(secondsSinceStart: 320, isMatched: false)
        XCTAssertEqual(finding.phase, .notFound, "120 s after the tap")
    }

    // MARK: - S2: the allowance counts only once the line was on screen

    func testADimLineNoBannerCouldShowDoesNotUseUpTheVisit() {
        var watch = DimLightWatch()
        for second in 0...10 {
            XCTAssertFalse(watch.observe(lumens: 100, isWaiting: true, isOnScreen: false, at: Double(second)))
        }
        XCTAssertTrue(watch.observe(lumens: 100, isWaiting: true, isOnScreen: true, at: 11), "shows once a banner can carry it")
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: false, isOnScreen: true, at: 12))
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: true, isOnScreen: true, at: 20), "then once a visit, as before")
        XCTAssertFalse(watch.observe(lumens: 100, isWaiting: true, isOnScreen: true, at: 30))
    }

    // MARK: - m1: the rings go the moment the corners move the origin

    func testTheRingsGoWhenTheCornersMoveTheOrigin() {
        let first = SIMD3<Float>(0, 0, 0)
        let second = SIMD3<Float>(3, 0, 1)
        XCTAssertEqual(CornerTapMarks.shown(phase: .liningUp, first: first, second: second, cornersMovedTheOrigin: false), [first, second])
        XCTAssertEqual(CornerTapMarks.shown(phase: .liningUp, first: first, second: second, cornersMovedTheOrigin: true), [])
    }

    // MARK: - m2 and m3: one name for the spot, and no "table" for a shelf

    func testTheSpotIsTheGreenSpotEverywhereAndNoLineSaysTable() {
        XCTAssertEqual(CO2PlacingHint.hint(isPositionChecked: true, guideHint: CO2GuideText.findingSpot, stage: .far, greenIsShown: false),
                       CO2GuideText.goToSpot, "the same line before and after the green is drawn")
        XCTAssertEqual(CO2PlacingHint.hint(isPositionChecked: true, guideHint: CO2GuideText.findingSpot, stage: .close, greenIsShown: false),
                       "Hold the iPad over the green spot for a moment")
        XCTAssertEqual(CO2GuideText.aimAtTheTop, "Aim at where the sensor sits")
        for text in [CO2PlacingHint.holdOverTheSpot, CO2GuideText.aimAtTheTop] {
            XCTAssertFalse(text.lowercased().contains("table"), text)
            XCTAssertFalse(text.lowercased().contains("pin"), text)
        }
        assertInTheTable([CO2PlacingHint.holdOverTheSpot, CO2GuideText.aimAtTheTop])
    }

    // MARK: - m5: the place line keeps the kind of the line it replaces

    func testTheLineThatFindsThePlaceAgainIsMustAct() {
        XCTAssertEqual(AppMessage.annotateFindItsPlaceAgain.kind, .mustAct)
        XCTAssertEqual(AppMessage.annotateFindItsPlaceAgain.kind, AppMessage.annotatePositionLost.kind)
    }

    // MARK: - m7: no saved map and a map that couldn't be opened are told apart

    func testTheCameraScreenSaysWhyItCantPlaceTruly() {
        XCTAssertEqual(AppWords.cameraNotAvailable(triedTheSavedMap: false),
                       "Use Review in 3D to change samplers and vents, since the camera can't find this room again from its scan.")
        XCTAssertEqual(AppWords.cameraNotAvailable(triedTheSavedMap: true),
                       "Use Review in 3D to change samplers and vents, since the iPad couldn't open this room's saved scan for the camera.")
        assertInTheTable([AppWords.cameraNotAvailable(triedTheSavedMap: false), AppWords.cameraNotAvailable(triedTheSavedMap: true)])
    }

    // MARK: - m8: after giving up, the line names every way out on screen

    func testTheGivenUpLineNamesTheScanButtonWhenItShows() {
        XCTAssertEqual(ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true, scanButtonTitle: nil), ComeBackGivenUp.line)
        XCTAssertEqual(ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true, scanButtonTitle: "Scan Again"),
                       "The iPad couldn't confirm its place on this visit. Tap Find the Room Again, place in Review in 3D, or tap Scan Again.")
        XCTAssertEqual(ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true, scanButtonTitle: "Scan as New Room"),
                       "The iPad couldn't confirm its place on this visit. Tap Find the Room Again, place in Review in 3D, or tap Scan as New Room.")
        XCTAssertFalse(ComeBackGivenUp.showsTheSavedMapLine(offersFindTheRoomAgain: true), "one line, nothing stacked")
        XCTAssertTrue(ComeBackGivenUp.showsTheSavedMapLine(offersFindTheRoomAgain: false))
        assertInTheTable([ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true, scanButtonTitle: "Scan Again"),
                          ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true, scanButtonTitle: "Scan as New Room")])
    }

    // MARK: - m9: the first request shows at once

    func testTheChecksFirstRequestShowsAtOnce() {
        var line = PositionCheckLine()
        XCTAssertNil(line.observe(isChecking: true, request: nil, at: 0))
        XCTAssertEqual(line.observe(isChecking: true, request: .forTheFloor, at: 0.5), WorldFrameTexts.pointAtTheFloor)
        XCTAssertEqual(line.observe(isChecking: true, request: .toLookAround, at: 1), WorldFrameTexts.pointAtTheFloor, "held between requests")
        XCTAssertEqual(line.observe(isChecking: true, request: nil, at: 3), PositionCheckLine.wallsAndFloor)
    }

    // MARK: - m10: at 180 s one line, Keep Looking the one prominent button, the rest small below

    func testAt180SecondsKeepLookingIsTheOneProminentButtonAndTheOfferHasNoLine() {
        var finding = RoomFinding()
        XCTAssertNil(finding.prominentButton)
        XCTAssertTrue(finding.asksTheCornerQuestion)
        finding.observe(secondsSinceStart: 60, isMatched: false)
        XCTAssertNil(finding.prominentButton, "at 60 s the two buttons stay as they were")
        finding.observe(secondsSinceStart: 180, isMatched: false)
        XCTAssertEqual(finding.prominentButton, .keepLooking)
        XCTAssertEqual(finding.smallButtons, [.openReview, .scanAgain])
        XCTAssertFalse(finding.asksTheCornerQuestion, "Line Up by Corners stays as a small button, without its question")
        XCTAssertEqual(RoomFinding.smallButtons(of: CO2PlacementRules.findingButtons(for: .notFound)), [.backToTheReading])
    }
}
