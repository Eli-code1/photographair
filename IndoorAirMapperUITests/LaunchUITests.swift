import XCTest

/// The basic flows of spec §107. RoomPlan capture is deliberately not automated.
@MainActor
final class LaunchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(seedingDemo: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"] + (seedingDemo ? ["-seedDemoProject"] : [])
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Kept in the result bundle so each screen can be checked by eye after a run.
    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLaunchShowsProjectsScreen() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Projects"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Projects"].exists)
        XCTAssertTrue(app.staticTexts["No Projects Yet"].waitForExistence(timeout: 5))
        attachScreenshot("projects-empty", of: app)
    }

    func testNewProjectOpensForm() {
        let app = launch()
        element("projects.newProjectButton", in: app).tap()
        XCTAssertTrue(element("newProject.nameField", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["newProject.createButton"].isEnabled)
        attachScreenshot("new-project-form", of: app)
    }

    func testCreatedProjectAppearsInList() {
        let app = launch()
        element("projects.newProjectButton", in: app).tap()
        let nameField = element("newProject.nameField", in: app)
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Engineering 214")
        let create = app.buttons["newProject.createButton"]
        XCTAssertTrue(create.isEnabled)
        create.tap()
        XCTAssertTrue(element("projects.card.Engineering 214", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["0 rooms • 0 samplers"].exists)
        attachScreenshot("projects-with-project", of: app)
    }

    func testOpeningProjectShowsRoomList() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["1 room • 2 samplers"].exists)
        card.tap()
        XCTAssertTrue(element("project.roomsList", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("project.viewRoom.Classroom 101", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("project.addRoomButton", in: app).exists)
        XCTAssertTrue(element("project.exportButton", in: app).exists)
        attachScreenshot("project-with-room", of: app)
    }

    /// The simulator has no LiDAR, so this is the unsupported device path of spec §8 and §114.
    func testRoomDetailExplainsUnsupportedDevice() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let viewRoom = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(viewRoom.waitForExistence(timeout: 5))
        viewRoom.tap()
        XCTAssertTrue(element("room.unsupportedDeviceMessage", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["room.scanButton"].isEnabled)
        // No AR session holds this room, so Annotate in AR is not offered (Task 26).
        XCTAssertFalse(element("room.annotateButton", in: app).exists)
        XCTAssertTrue(element("room.reviewButton", in: app).exists)
        attachScreenshot("room-detail-unsupported", of: app)
    }

    func testSwipeToDeleteAsksBeforeDeleting() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.swipeLeft()
        app.buttons["Delete"].tap()
        let confirm = app.buttons["Delete Project"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(card.exists, "Nothing is deleted until the user confirms.")
        attachScreenshot("delete-confirmation", of: app)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No Projects Yet"].waitForExistence(timeout: 5))
    }

    func testScanAnotherRoomCreatesAndOpensTheRoom() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        element("project.addRoomButton", in: app).tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars["Room 102"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("room.scanButton", in: app).exists)
    }

    /// Room metadata saves on its own (spec §94), so leaving the screen right after typing keeps the edit.
    func testRoomMetadataEditIsSavedWithoutASaveButton() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let viewRoom = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(viewRoom.waitForExistence(timeout: 5))
        viewRoom.tap()
        let roomNumber = app.textFields["room.roomNumberField"]
        XCTAssertTrue(roomNumber.waitForExistence(timeout: 5))
        roomNumber.tap()
        // The demo room already has a room number, so select it all and type over it (a tap puts the
        // cursor where the finger lands, so deleting from there can leave part of the old number).
        roomNumber.typeKey("a", modifierFlags: .command)
        roomNumber.typeText("101B")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(viewRoom.waitForExistence(timeout: 5))
        viewRoom.tap()
        XCTAssertTrue(roomNumber.waitForExistence(timeout: 5))
        XCTAssertEqual(roomNumber.value as? String, "101B")
    }

    func testSettingsShowsPrivacyTextAndDemoButton() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        XCTAssertTrue(element("settings.privacyText", in: app).waitForExistence(timeout: 5))
        let loadDemo = element("settings.loadDemoButton", in: app)
        XCTAssertTrue(loadDemo.exists)
        attachScreenshot("settings", of: app)
        loadDemo.tap()
        XCTAssertTrue(app.alerts["Demo Project Added"].waitForExistence(timeout: 5))
    }
}
