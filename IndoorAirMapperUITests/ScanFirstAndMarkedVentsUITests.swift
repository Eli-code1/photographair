import XCTest

/// Task 66: scan first on a room not yet scanned. Portrait. The simulator has no LiDAR, so Scan Room
/// is drawn but cannot be tapped. The marked vent and the type question are checked in
/// DesignAVentsUITests.
@MainActor
final class ScanFirstAndMarkedVentsUITests: XCTestCase {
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
        guard let directory = ProcessInfo.processInfo.environment["T66_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func openProject(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"] + arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
        card.tap()
        return app
    }

    func testARoomNotYetScannedShowsScanRoomFirstAndNothingElseOfTheScan() {
        let app = openProject([])
        element("project.addRoomButton", in: app).tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitUntilExists(timeout: 5))
        nameField.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars["Room 102"].waitUntilExists(timeout: 5))
        let scan = app.buttons["room.scanButton"]
        XCTAssertTrue(scan.waitUntilExists(timeout: 5))
        XCTAssertEqual(scan.label, "Scan Room")
        XCTAssertFalse(element("room.annotateButton", in: app).exists, "no annotation before a scan")
        XCTAssertFalse(element("room.hvacCandidatesButton", in: app).exists, "no candidates before a scan")
        // The big button is the first thing on the screen, over the whole width.
        XCTAssertGreaterThan(scan.frame.width, app.frame.width * 0.7)
        save("t66-room-unscanned", app)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let scanFromRow = element("project.scanRoom.Room 102", in: app)
        XCTAssertTrue(scanFromRow.waitUntilExists(timeout: 5), "the new room's row offers Scan Room")
        XCTAssertFalse(element("project.scanRoom.Classroom 101", in: app).exists, "a scanned room has no Scan Room on its row")
        save("t66-project-rows", app)

        element("project.viewRoom.Classroom 101", in: app).tap()
        let review = app.buttons["room.reviewButton"]
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        XCTAssertEqual(review.label, "Review in 3D", "a scanned room that cannot be found again opens Review in 3D first")
        XCTAssertEqual(app.buttons["room.scanButton"].label, "Scan Again")
        XCTAssertGreaterThan(review.frame.minY, 0)
        XCTAssertLessThan(review.frame.minY, app.buttons["room.scanButton"].frame.minY, "the big button is on top")
        save("t66-room-scanned", app)
    }
}
