import XCTest

/// Task b109: finishing a scan saves where the iPad is with the room, and the room's screen shows it as one label and
/// value row. Task 90: the row shows the street and town only, never the numbers, and there's no row without a name.
/// Apple Maps is never asked here: `-uiTestingPlaceName` gives a fixed name, and without it a UI test launch has none.
/// The location is simulated (`-uiTestingRoomLocation`), so iPadOS asks nothing and no real place is used;
/// the scan is the real scan flow with the stand-in capture (`-useMockRoomCapture`), since the simulator can't scan.
/// Screenshots go to ROOM_LOCATION_SCREENSHOT_DIR when set, and into the result bundle.
@MainActor
final class RoomLocationUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, of app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["ROOM_LOCATION_SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// The simulator may ask for the camera the first time; the answer is the person's, so the test gives it.
    private func allowTheCameraIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Allow", "OK"] where springboard.buttons[title].firstMatch.waitUntilExists(timeout: 2) {
            springboard.buttons[title].firstMatch.tap()
            return
        }
    }

    private func startScan(placeName: String? = "Main St, Madison") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-useMockRoomCapture", "-roomLocationScanHarness",
                               "-uiTestingRoomLocation", "43.0731,-89.4012"]
        if let placeName { app.launchArguments += ["-uiTestingPlaceName", placeName] }
        app.launch()

        let start = element("scan.startButton", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 15), "the scan's guidance")
        start.tap()
        allowTheCameraIfAsked()
        XCTAssertTrue(element("scan.mockCaptureView", in: app).waitUntilExists(timeout: 15), "the scan runs")
        return app
    }

    private func finishScan(in app: XCUIApplication) {
        // Task 109: no minimum time, so Finish Room is on as soon as the stand-in capture runs (it used to wait 12 s).
        // A tap this early can ask about the walls and the floor; the test answers Finish Anyway.
        let finish = element("scan.finishButton", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: finish, timeout: 8))
        finish.tap()
        let finishAnyway = element("scan.finishQuestion.finishAnyway", in: app)
        if finishAnyway.waitUntilExists(timeout: 4) { finishAnyway.tap() }
        let close = element("scan.completeCloseButton", in: app)
        XCTAssertTrue(close.waitUntilExists(timeout: 20))
        close.tap()
    }

    func testAFinishedScanSavesTheRoomsLocationAndTheRoomScreenShowsItsStreetAndTown() {
        let app = startScan()
        save("room-location-scan-running", of: app)
        finishScan(in: app)

        let row = element("room.location", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 15), "the room screen shows the location")
        XCTAssertTrue(app.staticTexts["Location"].exists)
        XCTAssertTrue(app.staticTexts["Main St, Madison"].exists || row.label.contains("Main St, Madison"), row.label)
        XCTAssertFalse(row.label.contains("43.0731"), "no numbers: \(row.label)")
        XCTAssertFalse(row.label.contains("within"), "no accuracy: \(row.label)")
        let stored = element("roomLocationHarness.storedLocation", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == 'saved'"), on: stored, timeout: 5), "the store holds it (the read out the cancel test trusts)")
        save("room-location-row", of: app)
    }

    /// The owner: "if offline just show nothing for location". A saved location without a name has no row.
    func testASavedLocationWithoutANameShowsNoRow() {
        let app = startScan(placeName: nil)
        finishScan(in: app)
        XCTAssertTrue(element("room.nameField", in: app).waitUntilExists(timeout: 15))
        XCTAssertFalse(element("room.location", in: app).waitUntilExists(timeout: 3), "no row without a name")
        XCTAssertFalse(app.staticTexts["43.0731, -89.4012 (within 5 m)"].exists)
        XCTAssertFalse(element("room.turnOnLocationButton", in: app).exists, "the location was saved, so nothing to turn on")
        save("room-location-no-name", of: app)
    }

    func testACancelledScanDoesNotSaveItsLocation() {
        let app = startScan()
        element("scan.cancelButton", in: app).tap()
        XCTAssertTrue(element("room.nameField", in: app).waitUntilExists(timeout: 15))
        XCTAssertFalse(element("room.location", in: app).exists)
        // Audit TEST-11: not only one look at the screen: the store itself, read again for a while, so a save that
        // lands a moment later is seen too.
        let stored = element("roomLocationHarness.storedLocation", in: app)
        XCTAssertTrue(stored.waitUntilExists(timeout: 5))
        XCTAssertFalse(QuickWait.until(NSPredicate(format: "value == 'saved'"), on: stored, timeout: 6), "the cancelled scan saved a location")
        XCTAssertEqual(stored.value as? String, "none")
    }

    /// The demo project has no real place: no Location row.
    func testTheDemoRoomHasNoLocation() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-uiTestingCurrentBuild", "0"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        XCTAssertTrue(element("room.nameField", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("room.location", in: app).exists)
    }
}
