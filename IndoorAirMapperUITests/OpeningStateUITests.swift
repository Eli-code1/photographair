import XCTest

/// Task 30 on the demo room: open Door 1 in the review's inspector, see it drawn open, close it again. Task 103 (the
/// owner): the room screen has no History any more; the changes are still written (package tests). What the scene draws is read
/// from the door row's accessibility value (DEBUG builds), never from pixels. Screenshots go to
/// OPENING_SCREENSHOT_DIR when it is set (TEST_RUNNER_OPENING_SCREENSHOT_DIR for xcodebuild).
@MainActor
final class OpeningStateUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func screenshot(_ name: String, keep: Bool = false) {
        let picture = XCUIScreen.main.screenshot()
        // Task b111: kept in the result bundle too, so a run on the Mac Studio brings them back.
        if keep {
            let attachment = XCTAttachment(screenshot: picture)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        guard let directory = ProcessInfo.processInfo.environment["OPENING_SCREENSHOT_DIR"] else { return }
        try? picture.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    /// From the projects list the first time, from the room screen after that.
    private func openReview(in app: XCUIApplication) {
        let review = element("room.reviewButton", in: app)
        let card = element("projects.card.Demo Classroom", in: app)
        // The room screen when coming back from a closed review, else the projects list; whichever
        // shows first (until build 83 a launch spent 2 s looking for the room screen first).
        if QuickWait.firstOf([review, card], timeout: 10) != 0 {
            XCTAssertTrue(card.waitUntilExists(timeout: 10))
            card.tap()
            let room = element("project.viewRoom.Classroom 101", in: app)
            XCTAssertTrue(room.waitUntilExists(timeout: 10))
            room.tap()
            XCTAssertTrue(review.waitUntilExists(timeout: 5))
        }
        review.tap()
        XCTAssertTrue(element("review.resetButton", in: app).waitUntilExists(timeout: 10))
    }

    /// The Door 1 row of the review's room panel, scrolled into view.
    private func doorRow(in app: XCUIApplication) -> XCUIElement {
        let row = element("review.openingRow.Door 1", in: app)
        let panel = element("review.roomPanel", in: app)
        XCTAssertTrue(panel.waitUntilExists(timeout: 10))
        // Design D: the doors and windows are in the Room tab's plain list.
        for _ in 0..<5 {
            guard !(row.exists && row.isHittable) else { break }
            panel.swipeUp()
        }
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "Door 1 is listed")
        return row
    }

    private func setDoor1(_ state: String, in app: XCUIApplication) {
        doorRow(in: app).tap()
        XCTAssertTrue(element("opening.inspector", in: app).waitUntilExists(timeout: 5))
        let choice = element("opening.state.\(state)", in: app)
        XCTAssertTrue(choice.waitUntilExists(timeout: 5))
        choice.tap()
        let basis = element("opening.basis", in: app)
        XCTAssertTrue(basis.waitUntilExists(timeout: 5))
        let predicate = NSPredicate(format: "label == %@", "Set for this door.")
        XCTAssertTrue(QuickWait.until(predicate, on: basis, timeout: 5))
    }

    private func drawn(in app: XCUIApplication) -> String {
        (doorRow(in: app).value as? String) ?? ""
    }

    /// Task 103 (the owner: "hide the history from the public view"): the room screen, scrolled to its end, has no
    /// History row.
    private func assertNoHistoryRow(in app: XCUIApplication) {
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 5), "back on the room screen")
        for _ in 0..<6 { app.swipeUp() }
        XCTAssertFalse(element("room.history", in: app).exists, "no History row")
        XCTAssertFalse(app.staticTexts["History"].exists, "no History row")
        for _ in 0..<6 { app.swipeDown() }
    }

    /// The row of a door or window in the review's room panel, scrolled into view.
    private func openingRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
        let row = element("review.openingRow.\(name)", in: app)
        let panel = element("review.roomPanel", in: app)
        XCTAssertTrue(panel.waitUntilExists(timeout: 10))
        for _ in 0..<5 {
            guard !(row.exists && row.isHittable) else { break }
            panel.swipeUp()
        }
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "\(name) is listed")
        return row
    }

    /// The name of the door or window the scene lights up, or "none" (DEBUG builds).
    private func lit(in app: XCUIApplication) -> String {
        (element("review.debug.litOpening", in: app).value as? String) ?? ""
    }

    private func waitForLit(_ expected: String, in app: XCUIApplication) -> Bool {
        let value = element("review.debug.litOpening", in: app)
        return QuickWait.until(NSPredicate(format: "value == %@", expected), on: value, timeout: 5)
    }

    /// Task b85 (the owner): the door or window open in the inspector lights up in the scene and
    /// goes dark with Done, every door and window carries its name instead of a "?", a renamed
    /// window carries its new name, and the Room tab has no Objects key.
    func testTheChosenWindowLightsUpAndEveryOpeningCarriesItsName() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        openReview(in: app)

        XCTAssertTrue(waitForLit("none", in: app), "nothing is lit at first: \(lit(in: app))")
        let windowValue = (openingRow("Window 1", in: app).value as? String) ?? ""
        XCTAssertTrue(windowValue.hasSuffix("plate=Window 1"), "the window carries its name: \(windowValue)")
        XCTAssertFalse(windowValue.contains("question"), windowValue)
        let doorValue = (openingRow("Door 1", in: app).value as? String) ?? ""
        XCTAssertTrue(doorValue.hasSuffix("plate=Door 1"), "the door carries its name: \(doorValue)")
        XCTAssertFalse(app.staticTexts["Objects"].exists || app.staticTexts["OBJECTS"].exists, "no Objects key")
        screenshot("b85-room-tab-name-plates")

        openingRow("Window 1", in: app).tap()
        XCTAssertTrue(element("opening.inspector", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(waitForLit("Window 1", in: app), "the window lights up: \(lit(in: app))")
        screenshot("b85-window-lit")
        element("opening.done", in: app).tap()
        XCTAssertTrue(waitForLit("none", in: app), "Done puts the light out: \(lit(in: app))")

        // The door gets the same light, and choosing the window after it moves the light over.
        openingRow("Door 1", in: app).tap()
        XCTAssertTrue(waitForLit("Door 1", in: app), "the door lights up: \(lit(in: app))")
        element("opening.done", in: app).tap()
        XCTAssertTrue(waitForLit("none", in: app), lit(in: app))

        // A renamed window carries its new name.
        openingRow("Window 1", in: app).tap()
        let rename = element("opening.rename", in: app)
        XCTAssertTrue(rename.waitUntilExists(timeout: 5))
        rename.tap()
        // An alert's text field is reached through the alert; its identifier doesn't carry over.
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitUntilExists(timeout: 5), "the rename field")
        field.tap()
        field.typeText("By the Sink")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(waitForLit("By the Sink", in: app), "the light stays on the renamed window: \(lit(in: app))")
        element("opening.done", in: app).tap()
        XCTAssertTrue(waitForLit("none", in: app), lit(in: app))
        let renamed = (openingRow("By the Sink", in: app).value as? String) ?? ""
        XCTAssertTrue(renamed.hasSuffix("plate=By the Sink"), "the plate shows the new name: \(renamed)")
        screenshot("b85-renamed-window")
    }

    /// Task b108 (the owner): a closed window has a filled glass pane; VoiceOver says each row's own state, and the
    /// key under the list is gone. Task b111 (the owner: "Windows will likely be all sealed or kinda open ...
    /// probably not just huge holes in the wall"): an open or partly open window shows the same soft blue glass. Task 106
    /// (the owner: "focus on US windows"): its lower sash is raised in front of the upper one, leaving a gap at the
    /// bottom, half the opening when open and a fifth partly open. Light and dark.
    func testEveryWindowShowsItsGlassAndAnOpenOneHasItsLowerSashRaised() {
        checkWindowStates(dark: false)
    }

    func testEveryWindowShowsItsGlassInDarkMode() {
        checkWindowStates(dark: true)
    }

    private func checkWindowStates(dark: Bool) {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"] + (dark ? ["-uiTestingDarkMode"] : [])
        app.launch()
        openReview(in: app)

        XCTAssertFalse(element("review.openingLegend", in: app).exists, "no key under the doors and windows")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "In the drawing")).firstMatch.exists, "no key text")
        let look = dark ? "dark" : "light"
        // The demo's windows start closed, and tapping the current state records nothing, so closed comes last.
        let expected = [("open", "Open", "open gap=50 glass=filled"), ("partiallyOpen", "Partly Open", "partiallyOpen gap=20 glass=filled"),
                        ("closed", "Closed", "closed gap=0 glass=filled")]
        for (state, title, drawing) in expected {
            openingRow("Window 1", in: app).tap()
            XCTAssertTrue(element("opening.inspector", in: app).waitUntilExists(timeout: 5))
            let choice = element("opening.state.\(state)", in: app)
            XCTAssertTrue(choice.waitUntilExists(timeout: 5), state)
            choice.tap()
            XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "Set for this window."), on: element("opening.basis", in: app), timeout: 5), state)
            screenshot("b111-window-\(state)-\(look)-lit", keep: true)
            element("opening.done", in: app).tap()
            let row = openingRow("Window 1", in: app)
            XCTAssertTrue(((row.value as? String) ?? "").hasPrefix(drawing), "\(state): \(String(describing: row.value))")
            XCTAssertEqual(row.label, "Window 1, \(title)", "VoiceOver says the state")
            screenshot("b111-window-\(state)-\(look)", keep: true)
        }
    }

    func testOpeningAndClosingDoor1IsDrawnAndTheRoomScreenHasNoHistory() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        openReview(in: app)

        // The demo room says all doors are closed.
        XCTAssertTrue(drawn(in: app).hasPrefix("closed leaf=0"), drawn(in: app))
        setDoor1("open", in: app)
        screenshot("01-door1-open-inspector")
        element("opening.done", in: app).tap()
        XCTAssertTrue(drawn(in: app).hasPrefix("open leaf=80"), "the door is drawn swung open: \(drawn(in: app))")
        screenshot("02-door1-drawn-open")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        assertNoHistoryRow(in: app)
        screenshot("03-room-screen-no-history")

        openReview(in: app)
        // Review of task 103 (should-fix 3): the change was written. A Review in 3D opened again reads it back from
        // the iPad's store, so it draws the door open before anything else changes it.
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value BEGINSWITH %@", "open leaf=80"), on: doorRow(in: app), timeout: 10),
                      "the door change was saved: \(drawn(in: app))")
        setDoor1("closed", in: app)
        element("opening.done", in: app).tap()
        XCTAssertTrue(drawn(in: app).hasPrefix("closed leaf=0"), drawn(in: app))
        screenshot("04-door1-drawn-closed")
    }

    /// Review of task 103 (minor 5): with Door 1 answered on its own, changing the room's answer for all doors asks
    /// whether Door 1 changes too, and on an iPad the question pops up from the Doors answer row, not from the middle
    /// of the screen. All Doors then draws Door 1 with the room's answer.
    func testTheAllDoorsQuestionPopsUpFromTheDoorsAnswer() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        openReview(in: app)
        setDoor1("open", in: app)
        element("opening.done", in: app).tap()
        XCTAssertTrue(drawn(in: app).hasPrefix("open leaf=80"), drawn(in: app))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 5), "back on the room screen")

        let choices = element("room.doorQuestion.choices", in: app)
        for _ in 0..<6 {
            guard !(choices.exists && choices.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(choices.waitUntilExists(timeout: 5))
        choices.buttons["Partly Open"].tap()
        let all = element("room.changes.roomAnswer.all", in: app)
        XCTAssertTrue(all.waitUntilExists(timeout: 10), "the room asks about Door 1")
        screenshot("05-all-doors-question", keep: true)
        if UIDevice.current.userInterfaceIdiom == .pad {
            let row = element("room.doorQuestion", in: app).frame.union(choices.frame)
            let gap = max(0, max(row.minY - all.frame.maxY, all.frame.minY - row.maxY))
            XCTAssertLessThan(gap, 320, "pops up from the Doors answer: row \(row), button \(all.frame)")
        }
        all.tap()

        openReview(in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value BEGINSWITH %@", "partiallyOpen"), on: doorRow(in: app), timeout: 10),
                      "Door 1 takes the room's answer: \(drawn(in: app))")
    }
}
