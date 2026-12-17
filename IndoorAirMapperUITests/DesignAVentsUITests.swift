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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates"] + arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 5))
        room.tap()
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitUntilExists(timeout: 5))
        XCTAssertEqual(candidates.label.hasPrefix("Possible Vents"), true, candidates.label)
        candidates.tap()
        return app
    }

    /// The vent list says only what the user decides, and its type question has three tiles with the
    /// suggested one chosen. (Two tests until build 83, one after the other on one launch.)
    func testTheVentListSaysOnlyWhatTheUserDecidesAndTheTypeQuestionHasThreeTiles() {
        let app = openVentList([])
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].waitUntilExists(timeout: 10), "the count is in the title")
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
        XCTAssertFalse(element("hvacConfirm.moreTypes", in: app).exists, "the finer type is folded until More")
        // The first row is on the ceiling: once the suggestion is worked out (a small spinner until
        // then), air comes out is chosen for the person until they choose.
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
        XCTAssertTrue(app.buttons["Not Sure"].exists || app.segmentedControls.buttons["Not Sure"].exists, "More's unknown type reads Not Sure")
        save("design-a-type-question-not-sure", app)
        element("hvacConfirm.cancelButton", in: app).tap()
    }

    /// Task b85, ruling 2: a vent confirmed during the scan is taken as it was. The answer given in
    /// the chooser during the scan ("Air goes in") is its type; nothing asks again.
    func testAMarkAnsweredDuringTheScanIsSavedWithItsAnswerAndNotAskedAgain() {
        let app = openVentList(["-seedScanMarkAnswered"])
        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 10), "the marked vent is saved, not listed")
        XCTAssertFalse(element("hvacReview.marked", in: app).exists, "no group that asks")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.marked.'")).firstMatch.exists, "no tiles")
        self.save("b85-marked-answered-kept", app)
        let vent = openReviewVents(app)
        XCTAssertTrue(vent.label.hasPrefix("Return 1"), vent.label)
    }

    /// Task b85, ruling 2: a vent confirmed during the scan without an answer is kept too; its type
    /// stays unknown, and the air question waits in the Vents tab of Review in 3D.
    func testAMarkWithoutAnAnswerIsKeptAndItsQuestionWaitsInReview() {
        let app = openVentList(["-seedScanMark"])
        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 10), "the marked vent is saved, not listed")
        XCTAssertFalse(element("hvacReview.marked", in: app).exists, "no group that asks")
        XCTAssertFalse(app.buttons["hvacReview.confirm.B3D13A10-0000-4000-8000-000000000050"].exists, "the marked vent has no row")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.answer.airComesOut'")).firstMatch.exists, "no question on the list")
        save("b85-marked-kept", app)
        let vent = openReviewVents(app)
        XCTAssertTrue(vent.label.hasPrefix("Unknown 1"), vent.label)
        vent.tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 10) || element("review.inspector", in: app).waitUntilExists(timeout: 5),
                      "the vent opens in Review in 3D, where its question is")
        save("b85-marked-kept-review", app)
    }

    /// From the vent list, back to the room and into the Vents tab of Review in 3D: its one vent.
    private func openReviewVents(_ app: XCUIApplication) -> XCUIElement {
        element("hvacReview.closeButton", in: app).tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitUntilExists(timeout: 10))
        review.tap()
        let vents = element("review.segment.Vents", in: app)
        XCTAssertTrue(vents.waitUntilExists(timeout: 10))
        vents.tap()
        let vent = element("review.hvacRow", in: app)
        XCTAssertTrue(vent.waitUntilExists(timeout: 5), "the kept vent is in the room")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "review.hvacRow").count, 1)
        return vent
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
        chooser.assertCloses("the chooser goes after a tile", staysGoneFor: 1)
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
