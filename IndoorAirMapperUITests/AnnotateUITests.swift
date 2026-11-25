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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 10))
        return app
    }

    /// Written to TEST_RUNNER_ANNOTATE_SCREENSHOT_DIR when that is set, for the report.
    private func saveScreenshot(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["ANNOTATE_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    /// The demo room's screen: Annotate in AR is not offered without a session for the room, the room
    /// form has a room number but no building or floor, and the conditions are full questions with
    /// plain choices. (Three tests until build 83, one after the other on one launch.)
    func testTheRoomScreenOffersNoAnnotateAndAsksPlainQuestions() {
        let app = openDemoRoom()
        XCTAssertFalse(element("room.annotateButton", in: app).exists, "no annotate: the button")
        XCTAssertFalse(app.buttons["Place Samplers and Vents"].exists, "no annotate: the old button")
        // The demo room was never scanned with the camera, so neither the Annotate action nor a
        // note about it is shown: what is not available is not offered.
        XCTAssertFalse(element("room.sessionEndedNote", in: app).exists, "no annotate: no note")
        XCTAssertFalse(app.staticTexts["Use Review in 3D to add or move things. To place with the camera again, scan it as a new room."].exists, "no annotate: no line")
        saveScreenshot("room-screen")

        // The room form.
        XCTAssertTrue(app.textFields["room.roomNumberField"].exists, "room form: the room number")
        XCTAssertFalse(app.textFields["Building"].exists, "room form: no building")
        XCTAssertFalse(app.textFields["Floor"].exists, "room form: no floor")
        XCTAssertFalse(app.staticTexts["Cartridge ID"].exists, "room form: no cartridge ID")

        // The conditions.
        let hvac = element("room.hvacQuestion", in: app)
        if !hvac.exists { app.swipeUp() }
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5), "conditions: the heating question")
        XCTAssertEqual(hvac.label, "Is the heating or air conditioning running right now?")
        let choices = element("room.hvacQuestion.choices", in: app)
        for choice in ["Running", "Not Running", "Not Sure"] {
            XCTAssertTrue(choices.buttons[choice].exists, choice)
        }
        XCTAssertFalse(app.staticTexts["HVAC appears:"].exists)
        XCTAssertEqual(element("room.doorQuestion", in: app).label, "Are the doors open?")
        XCTAssertEqual(element("room.windowQuestion", in: app).label, "Are the windows open?")
        for choice in ["Open", "Partly Open", "Closed", "Not Sure"] {
            XCTAssertTrue(element("room.doorQuestion.choices", in: app).buttons[choice].exists, choice)
        }
        choices.buttons["Running"].tap()
        XCTAssertTrue(choices.buttons["Running"].isSelected, "conditions: Running is chosen")
        saveScreenshot("room-form")
    }

    /// Task 53: a room with the map of its scan offers "Annotate in AR" again although no
    /// session holds it. The simulator has no LiDAR and the demo room has no saved map, so
    /// `-uiTestingRoomCanComeBack` tells the room screen. The annotation screen then finds no
    /// map in the store and says what it says for a room without one.
    func testARoomThatCanComeBackOffersAnnotateInARAgain() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-uiTestingRoomCanComeBack"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let annotate = element("room.annotateButton", in: app)
        XCTAssertTrue(annotate.waitUntilExists(timeout: 10))
        saveScreenshot("room-screen-come-back")
        annotate.tap()
        XCTAssertTrue(element("annotate.notAvailable", in: app).waitUntilExists(timeout: 10))
        element("annotate.close", in: app).tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 10))
    }
}
