import XCTest

/// The basic flows of spec §107. RoomPlan capture is deliberately not automated.
@MainActor
final class LaunchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(seedingDemo: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore"] + (seedingDemo ? ["-seedDemoProject"] : [])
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

    func testProductionStartupOpensSettingsAndPrivacyPolicy() {
        let app = XCUIApplication()
        app.launch()
        let skipPractice = element("tutorial.skip", in: app)
        if skipPractice.waitUntilExists(timeout: 3) { skipPractice.tap() }
        let whatsNew = element("whatsNew.continue", in: app)
        if whatsNew.waitUntilExists(timeout: 4) {
            whatsNew.tap()
        }
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitUntilExists(timeout: 12))
        settings.tap()
        XCTAssertTrue(element("settings.version", in: app).waitUntilExists(timeout: 10))
        let privacy = element("settings.privacyPolicyLink", in: app)
        XCTAssertTrue(privacy.exists)
        privacy.tap()
        XCTAssertTrue(app.navigationBars["Privacy policy"].waitUntilExists(timeout: 10))
        attachScreenshot("production-privacy", of: app)
    }

    func testFirstInstallPracticeUsesSampleStateAndCanBeReopened() {
        let app = XCUIApplication()
        let launch = ["-uiTestingTemporaryDiskStore", "-uiTestingFirstRunTutorial", "-uiTestingCurrentBuild", "0"]
        app.launchArguments = launch + ["-firstRunTutorial.completed", "NO"]
        app.launch()

        let title = element("tutorial.lesson", in: app)
        let next = element("tutorial.continue", in: app)
        XCTAssertTrue(title.waitUntilExists(timeout: 10))
        XCTAssertEqual(title.label, "Let's practice a scan")
        XCTAssertEqual(next.label, "Finish Room")
        XCTAssertFalse(next.isEnabled)
        for surface in ["Walls", "Floor", "Ceiling"] { element("tutorial.surface.\(surface)", in: app).tap() }
        attachScreenshot("tutorial-scan", of: app)
        next.tap()

        XCTAssertEqual(title.label, "Not sure which way the air goes?")
        element("tutorial.vent.Not Sure", in: app).tap()
        XCTAssertTrue(element("tutorial.feedback", in: app).label.contains("Vent kept"))
        attachScreenshot("tutorial-vent", of: app)
        next.tap()

        XCTAssertEqual(title.label, "Review pictures before uploading to LabKey")
        element("tutorial.picture.Name badge", in: app).tap()
        XCTAssertTrue(element("tutorial.feedback", in: app).label.contains("The badge stays"))
        attachScreenshot("tutorial-pictures", of: app)
        next.tap()
        XCTAssertTrue(app.navigationBars["Projects"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.staticTexts["No Projects Yet"].exists)

        app.terminate()
        app.launchArguments = launch
        app.launch()
        XCTAssertTrue(app.navigationBars["Projects"].waitUntilExists(timeout: 10))
        XCTAssertFalse(title.exists)

        element("projects.settingsButton", in: app).tap()
        let practice = element("settings.practiceTutorial", in: app)
        for _ in 0..<8 where !practice.isHittable { app.swipeUp() }
        XCTAssertTrue(practice.isHittable)
        practice.tap()
        XCTAssertTrue(title.waitUntilExists(timeout: 5))
        element("tutorial.skip", in: app).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitUntilExists(timeout: 5))
    }

    /// The empty store: the Projects screen, the new project form with Create off, and a created
    /// project in the list. (Three tests until build 83, one after the other on one launch.)
    func testAnEmptyStoreShowsNoProjectsAndANewProjectIsCreated() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Projects"].waitUntilExists(timeout: 10), "projects screen: the title bar")
        XCTAssertTrue(app.staticTexts["Projects"].exists, "projects screen: the title")
        XCTAssertTrue(app.staticTexts["No Projects Yet"].waitUntilExists(timeout: 5), "projects screen: says there are none")
        attachScreenshot("projects-empty", of: app)

        element("projects.newProjectButton", in: app).tap()
        let nameField = element("newProject.nameField", in: app)
        XCTAssertTrue(nameField.waitUntilExists(timeout: 5), "new project form: the name field")
        XCTAssertFalse(app.buttons["newProject.createButton"].isEnabled, "new project form: Create is off without a name")
        attachScreenshot("new-project-form", of: app)

        nameField.tap()
        nameField.typeText("Engineering 214")
        let create = app.buttons["newProject.createButton"]
        XCTAssertTrue(create.isEnabled, "created project: Create is on with a name")
        create.tap()
        XCTAssertTrue(element("projects.card.Engineering 214", in: app).waitUntilExists(timeout: 5), "created project: its card")
        XCTAssertTrue(app.staticTexts["0 rooms, 0 samplers"].exists, "created project: its counts")
        attachScreenshot("projects-with-project", of: app)
    }

    /// The demo project: its rooms, the room screen of a device without LiDAR (spec §8 and §114),
    /// a room number that is still there when you come back to the room, with no Save button (spec §94; that it is
    /// saved on the disk across a relaunch is `RelaunchUITests`, audit TEST-11), and a new room. (Four tests until
    /// build 83, one after the other on one launch.)
    func testTheDemoProjectOpensItsRoomsAndTheRoomScreen() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.staticTexts["1 room, 2 samplers"].exists, "project list: the demo's counts")
        card.tap()
        XCTAssertTrue(element("project.roomsList", in: app).waitUntilExists(timeout: 5), "project: the rooms list")
        let viewRoom = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 5), "project: the demo room")
        XCTAssertTrue(element("project.addRoomButton", in: app).exists, "project: Add room")
        XCTAssertTrue(element("project.exportButton", in: app).exists, "project: Export")
        attachScreenshot("project-with-room", of: app)

        // The simulator has no LiDAR, so this is the unsupported device path.
        viewRoom.tap()
        XCTAssertTrue(element("room.unsupportedDeviceMessage", in: app).waitUntilExists(timeout: 5), "room screen: says the iPad can't scan")
        XCTAssertFalse(app.buttons["room.scanButton"].isEnabled, "room screen: Scan is off")
        // No AR session holds this room, so Annotate in AR is not offered (Task 26).
        XCTAssertFalse(element("room.annotateButton", in: app).exists, "room screen: no Annotate in AR")
        XCTAssertTrue(element("room.reviewButton", in: app).exists, "room screen: Review in 3D")
        attachScreenshot("room-detail-unsupported", of: app)

        // Room metadata saves on its own, so leaving the screen right after typing keeps the edit.
        let roomNumber = app.textFields["room.roomNumberField"]
        XCTAssertTrue(roomNumber.waitUntilExists(timeout: 5), "room number: the field")
        // The demo room already has a room number. Wait until the field has the keyboard, select all
        // with Command A, delete, check it's empty, then type the new one. (A tap at the field's right
        // end still put the cursor in front of the right-aligned old number, so deletes did nothing
        // and the new number went before it: "101B101" in builds 85 and 86. Command A failed before
        // only because it came before the field had the keyboard.)
        roomNumber.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "hasKeyboardFocus == true"), on: roomNumber, timeout: 10),
                      "room number: the field has the keyboard")
        func typedNumber() -> String {
            let value = (roomNumber.value as? String) ?? ""
            return value == roomNumber.placeholderValue ? "" : value
        }
        for _ in 0..<3 where !typedNumber().isEmpty {
            app.typeKey("a", modifierFlags: .command)
            app.typeText(XCUIKeyboardKey.delete.rawValue)
        }
        XCTAssertEqual(typedNumber(), "", "room number: the old number is gone before typing")
        app.typeText("101B")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 5), "room number: back on the project")
        viewRoom.tap()
        XCTAssertTrue(roomNumber.waitUntilExists(timeout: 5), "room number: the field again")
        XCTAssertEqual(roomNumber.value as? String, "101B", "room number: still there when you come back, with no Save button (in memory; RelaunchUITests checks the disk)")

        // Scan another room: it is made and opened.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 5), "new room: back on the project")
        element("project.addRoomButton", in: app).tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitUntilExists(timeout: 5), "new room: the name")
        nameField.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars["Room 102"].waitUntilExists(timeout: 5), "new room: it opens")
        XCTAssertTrue(element("room.scanButton", in: app).exists, "new room: Scan")
    }

    func testSwipeToDeleteAsksBeforeDeleting() {
        let app = launch(seedingDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.swipeLeft()
        app.buttons["Delete"].tap()
        let confirm = app.buttons["Delete Project"]
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        XCTAssertTrue(card.exists, "Nothing is deleted until the user confirms.")
        attachScreenshot("delete-confirmation", of: app)
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No Projects Yet"].waitUntilExists(timeout: 5))
    }

    /// Task b110: Load Demo Project left Settings for the Developer section of Diagnostics.
    func testSettingsShowsPrivacyTextAndDiagnosticsLoadsTheDemo() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-uiTestingShowsDeveloper"]
        app.launch()
        element("projects.settingsButton", in: app).tap()
        XCTAssertTrue(element("settings.privacyText", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("settings.loadDemoButton", in: app).exists, "not in Settings")
        attachScreenshot("settings", of: app)
        let diagnostics = element("settings.diagnosticsLink", in: app)
        app.scrollGently(to: diagnostics, in: app)
        diagnostics.tap()
        let loadDemo = app.developerRow("settings.loadDemoButton")
        XCTAssertTrue(loadDemo.waitUntilExists(timeout: 5))
        loadDemo.tap()
        XCTAssertTrue(app.alerts["Demo Project Added"].waitUntilExists(timeout: 5))
    }
}
