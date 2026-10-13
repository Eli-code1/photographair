import XCTest

/// The room screen around live AR annotation, and the room form (Task 26). The simulator has
/// no AR session holding a room, so "Annotate in AR" must not be offered at all.
@MainActor
final class AnnotateUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoRoom() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitForExistence(timeout: 10))
        return app
    }

    /// Written to TEST_RUNNER_ANNOTATE_SCREENSHOT_DIR when that is set, for the report.
    private func saveScreenshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["ANNOTATE_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    func testAnnotateInARIsNotOfferedWithoutASessionForTheRoom() {
        let app = openDemoRoom()
        XCTAssertFalse(element("room.annotateButton", in: app).exists)
        XCTAssertFalse(app.buttons["Place Samplers and Vents"].exists)
        // The demo room was never scanned with the camera, so neither the Annotate action nor a
        // note about it is shown: what is not available is not offered.
        XCTAssertFalse(element("room.sessionEndedNote", in: app).exists)
        XCTAssertFalse(app.staticTexts["To add or move things, use Review in 3D. To place with the camera again, scan the room as a new room."].exists)
        saveScreenshot("room-screen")
    }

    /// Task 53: a room with the map of its scan offers "Annotate in AR" again although no
    /// session holds it. The simulator has neither LiDAR nor files in the in-memory store, so
    /// `-uiTestingRoomCanComeBack` tells the room screen. The annotation screen then finds no
    /// map in the store and says what it says for a room without one.
    func testARoomThatCanComeBackOffersAnnotateInARAgain() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-uiTestingRoomCanComeBack"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let annotate = element("room.annotateButton", in: app)
        XCTAssertTrue(annotate.waitForExistence(timeout: 10))
        saveScreenshot("room-screen-come-back")
        annotate.tap()
        XCTAssertTrue(element("annotate.notAvailable", in: app).waitForExistence(timeout: 10))
        element("annotate.close", in: app).tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitForExistence(timeout: 10))
    }

    func testRoomFormHasRoomNumberButNoBuildingOrFloor() {
        let app = openDemoRoom()
        XCTAssertTrue(app.textFields["room.roomNumberField"].exists)
        XCTAssertFalse(app.textFields["Building"].exists)
        XCTAssertFalse(app.textFields["Floor"].exists)
        XCTAssertFalse(app.staticTexts["Cartridge ID"].exists)
    }

    func testConditionsAreAskedAsFullQuestionsWithPlainChoices() {
        let app = openDemoRoom()
        let hvac = element("room.hvacQuestion", in: app)
        if !hvac.exists { app.swipeUp() }
        XCTAssertTrue(hvac.waitForExistence(timeout: 5))
        XCTAssertEqual(hvac.label, "Is the heating or air conditioning running right now?")
        let choices = element("room.hvacQuestion.choices", in: app)
        for choice in ["Running", "Not running", "Not sure"] {
            XCTAssertTrue(choices.buttons[choice].exists, choice)
        }
        XCTAssertFalse(app.staticTexts["HVAC appears:"].exists)
        XCTAssertEqual(element("room.doorQuestion", in: app).label, "Are the doors open?")
        XCTAssertEqual(element("room.windowQuestion", in: app).label, "Are the windows open?")
        for choice in ["Open", "Partly open", "Closed", "Not sure"] {
            XCTAssertTrue(element("room.doorQuestion.choices", in: app).buttons[choice].exists, choice)
        }
        choices.buttons["Running"].tap()
        XCTAssertTrue(choices.buttons["Running"].isSelected)
        saveScreenshot("room-form")
    }
}
