import XCTest

/// Task b109: finishing a scan saves where the iPad is with the room, and the room's screen shows it as one label and
/// value row. The location is simulated (`-uiTestingRoomLocation`), so iPadOS asks nothing and no real place is used;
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

    private func startScan() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-useMockRoomCapture", "-roomLocationScanHarness",
                               "-uiTestingRoomLocation", "43.0731,-89.4012"]
        app.launch()

        let start = element("scan.startButton", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 15), "the scan's guidance")
        start.tap()
        allowTheCameraIfAsked()
        XCTAssertTrue(element("scan.mockCaptureView", in: app).waitUntilExists(timeout: 15), "the scan runs")
        return app
    }

    func testAFinishedScanSavesTheRoomsLocationAndTheRoomScreenShowsIt() {
        let app = startScan()
        save("room-location-scan-running", of: app)
        let finish = element("scan.finishButton", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: finish, timeout: 20))
        finish.tap()
        let finishAnyway = element("scan.finishQuestion.finishAnyway", in: app)
        if finishAnyway.waitUntilExists(timeout: 4) { finishAnyway.tap() }
        let close = element("scan.completeCloseButton", in: app)
        XCTAssertTrue(close.waitUntilExists(timeout: 20))
        close.tap()

        let row = element("room.location", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 15), "the room screen shows the location")
        XCTAssertTrue(app.staticTexts["Location"].exists)
        XCTAssertTrue(app.staticTexts["43.0731, -89.4012 (within 5 m)"].exists || row.label.contains("43.0731, -89.4012 (within 5 m)"), row.label)
        save("room-location-row", of: app)
    }

    func testACancelledScanDoesNotSaveItsLocation() {
        let app = startScan()
        element("scan.cancelButton", in: app).tap()
        XCTAssertTrue(element("room.nameField", in: app).waitUntilExists(timeout: 15))
        XCTAssertFalse(element("room.location", in: app).exists)
    }

    /// The demo project has no real place: no Location row.
    func testTheDemoRoomHasNoLocation() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-uiTestingCurrentBuild", "0"]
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
