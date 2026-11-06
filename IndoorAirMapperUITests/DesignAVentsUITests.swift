import XCTest

/// Design batch A (review D, ranks 1, 2 and change 22): the vent list says only what the user
/// decides, the type question has three tiles with the suggested one preselected, and a tap on an
/// outline during the scan opens a small type chooser. Portrait. Pictures go to
/// DESIGN_A_SCREENSHOT_DIR when it is set.
@MainActor
final class DesignAVentsUITests: XCTestCase {
    private let sureID = "B3D13A10-0000-4000-8000-000000000058"
    private let likelyID = "B3D13A10-0000-4000-8000-000000000059"

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["DESIGN_A_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func openVentList(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates"] + arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 5))
        room.tap()
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitUntilExists(timeout: 5))
        XCTAssertEqual(candidates.label.hasPrefix("Vents Found"), true, candidates.label)
        candidates.tap()
        return app
    }

    /// The vent list says only what the user decides, and its type question has three tiles with the
    /// suggested one chosen. (Two tests until build 83, one after the other on one launch.)
    func testTheVentListSaysOnlyWhatTheUserDecidesAndTheTypeQuestionHasThreeTiles() {
        let app = openVentList([])
        XCTAssertTrue(app.navigationBars["Vents Found (3)"].waitUntilExists(timeout: 10), "the count is in the title")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Possible features'")).firstMatch.exists)
        for word in ["Likely", "Possible", "Unlikely", "Less likely"] {
            XCTAssertFalse(app.staticTexts[word].exists, "\(word) on the list")
        }
        let vent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.confirm.'")).firstMatch
        XCTAssertTrue(vent.exists)
        XCTAssertEqual(vent.label, "Vent")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.reject.'")).firstMatch.label, "Not a Vent")
        XCTAssertTrue(app.buttons["Show in Room"].exists)
        XCTAssertTrue(element("hvacReview.addMissedFeatureButton", in: app).exists)
        XCTAssertEqual(element("hvacReview.addMissedFeatureButton", in: app).label, "Add a Vent")
        let others = element("hvacReview.lessLikely", in: app)
        if others.exists { XCTAssertTrue(others.label.hasPrefix("Others ("), others.label) }
        save("design-a-vent-list", app)

        // The type question has three tiles and the suggested one is chosen.
        XCTAssertTrue(vent.waitUntilExists(timeout: 10), "type question: the first vent")
        vent.tap()
        XCTAssertTrue(app.navigationBars["Is This a Vent?"].waitUntilExists(timeout: 5))
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].exists)
        for (answer, title) in [("airComesOut", "Air comes out"), ("airGoesIn", "Air goes in"), ("cannotTell", "Not sure")] {
            XCTAssertEqual(element("hvacConfirm.answer.\(answer)", in: app).label, title)
        }
        XCTAssertFalse(element("hvacConfirm.answer.systemOff", in: app).exists, "The system is off is not asked")
        // The first row is on the ceiling: once the suggestion is worked out (a small spinner until
        // then), air comes out is chosen for the person until he chooses.
        let suggested = element("hvacConfirm.answer.airComesOut", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "isSelected == true"), on: suggested, timeout: 10))
        XCTAssertTrue(suggested.isSelected, "the suggested tile is preselected")
        XCTAssertTrue(element("hvacConfirm.saveButton", in: app).isEnabled)
        sleep(1)
        save("design-a-type-question", app)
        element("hvacConfirm.answer.cannotTell", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.answer.cannotTell", in: app).isSelected)
        XCTAssertFalse(element("hvacConfirm.answer.airComesOut", in: app).isSelected)
        element("hvacConfirm.more", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.moreTypes", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(app.buttons["Not sure"].exists || app.segmentedControls.buttons["Not sure"].exists, "More's unknown type reads Not sure")
        save("design-a-type-question-not-sure", app)
        element("hvacConfirm.cancelButton", in: app).tap()
    }

    func testAMarkAnsweredDuringTheScanShowsItsAnswerSetAndOneTapSavesIt() {
        let app = openVentList(["-seedScanMarkAnswered"])
        let group = element("hvacReview.marked", in: app)
        XCTAssertTrue(group.waitUntilExists(timeout: 10))
        XCTAssertEqual(group.label, "Marked during the scan (1)")
        let goesIn = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.marked.' AND identifier ENDSWITH '.answer.airGoesIn'")).firstMatch
        XCTAssertTrue(goesIn.exists)
        XCTAssertTrue(goesIn.isSelected, "the answer from the scan is set")
        let save = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.marked.' AND identifier ENDSWITH '.save'")).firstMatch
        XCTAssertTrue(save.exists)
        XCTAssertEqual(save.label, "Vent")
        self.save("design-a-marked-answered", app)
        save.tap()
        XCTAssertTrue(app.navigationBars["Vents Found (2)"].waitUntilExists(timeout: 10), "Vent did not save the vent")
        XCTAssertFalse(group.exists)
    }

    func testAMarkWithoutAnAnswerAsksAsBefore() {
        let app = openVentList(["-seedScanMark"])
        XCTAssertTrue(element("hvacReview.marked", in: app).waitUntilExists(timeout: 10))
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.marked.' AND identifier CONTAINS '.answer.'"))
        XCTAssertEqual(tiles.count, 3, "three tiles")
        save("design-a-marked-asks", app)
        let comesOut = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.marked.' AND identifier ENDSWITH '.answer.airComesOut'")).firstMatch
        comesOut.tap()
        XCTAssertTrue(app.navigationBars["Vents Found (2)"].waitUntilExists(timeout: 10), "one tap saves the vent")
    }

    func testATapOnAnOutlineDuringTheScanOpensTheChooserAndATileStoresTheAnswer() {
        let app = XCUIApplication()
        app.launchArguments = ["-scanOverlayHarness"]
        app.launch()
        let sure = element("ventHighlight.\(sureID)", in: app)
        XCTAssertTrue(sure.waitUntilExists(timeout: 15))
        XCTAssertFalse(element("scanChooser", in: app).exists, "nothing before a tap")
        sure.tap()
        let chooser = element("scanChooser", in: app)
        XCTAssertTrue(chooser.waitUntilExists(timeout: 5), "the tap did not open the chooser")
        for answer in ["airComesOut", "airGoesIn", "cannotTell"] {
            let tile = element("scanChooser.answer.\(answer)", in: app)
            XCTAssertTrue(tile.exists, answer)
            XCTAssertGreaterThanOrEqual(tile.frame.width, 44)
        }
        XCTAssertFalse(element("scanChooser.answer.systemOff", in: app).exists)
        XCTAssertTrue(element("scanChooser.close", in: app).exists)
        XCTAssertGreaterThan(chooser.frame.minY, sure.frame.maxY - 1, "under the outline it was opened for")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=2")
        save("design-a-scan-chooser", app)

        element("scanChooser.answer.airComesOut", in: app).tap()
        XCTAssertFalse(chooser.waitUntilExists(timeout: 1), "the chooser goes after a tile")
        XCTAssertEqual(element("harness.chooserReadout", in: app).label, "chooser=closed answers=airComesOut")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=2", "the mark stays")

        // The other outline: its chooser closes with the X and stores nothing.
        element("ventHighlight.\(likelyID)", in: app).tap()
        XCTAssertTrue(element("scanChooser", in: app).waitUntilExists(timeout: 5))
        element("scanChooser.close", in: app).tap()
        XCTAssertEqual(element("harness.chooserReadout", in: app).label, "chooser=closed answers=airComesOut")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=2 dismissed=0 shown=2")
        save("design-a-scan-chooser-closed", app)
    }
}
