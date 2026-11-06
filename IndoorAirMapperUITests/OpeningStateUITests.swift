import XCTest

/// Task 30 on the demo room: open Door 1 in the review's inspector, see it drawn open, find the
/// change in the room's History, close it again, and find two entries. What the scene draws is read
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

    private func screenshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["OPENING_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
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

    /// The changes of the room, from its History row (design batch B: one row on the room form
    /// with the count, opening the log).
    private func changeRows(in app: XCUIApplication, count: Int) -> XCUIElementQuery {
        let history = element("room.history", in: app)
        for _ in 0..<8 {
            guard !(history.exists && history.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(history.waitUntilExists(timeout: 5), "the History row is on the room screen")
        XCTAssertTrue(history.label.contains(count == 1 ? "1 change" : "\(count) changes"), history.label)
        history.tap()
        let add = element("room.changes.add", in: app)
        XCTAssertTrue(add.waitUntilExists(timeout: 5), "the History page lists the changes")
        return app.descendants(matching: .any).matching(identifier: "room.changes.row")
    }

    /// Back from the History page to the room screen.
    private func leaveHistory(in app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        // The room page is long and the list is lazy: after the pop the History row may be off
        // screen and not in the tree, so scroll down and then back up to find it.
        let history = element("room.history", in: app)
        _ = history.waitUntilExists(timeout: 5)
        for _ in 0..<8 {
            guard !history.exists else { break }
            app.swipeUp()
        }
        for _ in 0..<8 {
            guard !history.exists else { break }
            app.swipeDown()
        }
        XCTAssertTrue(history.waitUntilExists(timeout: 5), "back on the room page, the History row is found after scrolling")
    }

    func testOpeningAndClosingDoor1IsDrawnAndListedAsTwoChanges() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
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
        var rows = changeRows(in: app, count: 1)
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Door 1 opened"), rows.element(boundBy: 0).label)
        screenshot("03-changes-one-entry")
        leaveHistory(in: app)

        app.swipeDown()
        app.swipeDown()
        openReview(in: app)
        setDoor1("closed", in: app)
        element("opening.done", in: app).tap()
        XCTAssertTrue(drawn(in: app).hasPrefix("closed leaf=0"), drawn(in: app))
        screenshot("04-door1-drawn-closed")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        rows = changeRows(in: app, count: 2)
        XCTAssertEqual(rows.count, 2)
        // Newest first.
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Door 1 closed"), rows.element(boundBy: 0).label)
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Door 1 opened"), rows.element(boundBy: 1).label)
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Today"), rows.element(boundBy: 0).label)
        screenshot("05-changes-two-entries")
    }
}
