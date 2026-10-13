import XCTest

/// Task 39, point 7: a message that is for information is a plain line, without a warning
/// sign and without the word "warning". One screen each: the room screen, the annotation
/// screen, and the check list of the export.
/// Screenshots go to CALM_SCAN_SCREENSHOT_DIR when it is set, and are always attached.
@MainActor
final class CalmMessagesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["CALM_SCAN_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// No text on screen names a warning. `exceptingControls`: the titles of buttons and rows
    /// are actions, not messages (the room screen's "Scan Again" row), so they are left out.
    private func assertNoWordOfAlarm(in app: XCUIApplication, exceptingControls: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let controls = exceptingControls ? Set(app.buttons.allElementsBoundByIndex.map(\.label)) : []
        for text in app.staticTexts.allElementsBoundByIndex.map(\.label) where !controls.contains(text) {
            for word in ["warning", "suspect", "rescan", "scan again"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)", file: file, line: line)
            }
        }
    }

    private func openTheTestRoom(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
    }

    func testTheRoomScreenSaysWhatItKnowsInPlainLines() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates"]
        app.launch()
        openTheTestRoom(app)
        // The simulator has no scanner, so the room screen says that, as information, once.
        XCTAssertTrue(element("room.unsupportedDeviceMessage", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "room.unsupportedDeviceMessage").count, 1)
        // Design batch B: the room screen of a scanned room has "Scan Again" as a plain row
        // (review D, E7, kept). It is an action, not a message, so the words of alarm are looked
        // for in the lines only. The row is there, and it is a button, not a line.
        XCTAssertTrue(app.buttons["room.scanButton"].exists)
        XCTAssertEqual(app.buttons["room.scanButton"].label, "Scan Again")
        assertNoWordOfAlarm(in: app, exceptingControls: true)
        save("room-screen-information")
    }

    func testTheAnnotationScreenSaysThatItIsFindingItsPlaceInAPlainLine() {
        let app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness"]
        app.launch()
        XCTAssertTrue(element("harness.frameVerifying", in: app).waitForExistence(timeout: 15))
        element("harness.frameVerifying", in: app).tap()
        let status = element("annotate.status", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        // The line says what to do while the app looks for its place. No sign, no color.
        XCTAssertTrue(status.label.contains("Look around slowly at the walls and the floor."), status.label)
        for word in ["warning", "suspect", "rescan", "scan again", "lost"] {
            XCTAssertFalse(status.label.lowercased().contains(word), "\"\(word)\" in: \(status.label)")
        }
        save("annotation-screen-information")
    }

    func testTheCheckListOfTheExportHasNotesAndNoWarnings() {
        let app = XCUIApplication()
        // The test room has a check of its scan from an older version of the rule: that is
        // a note of the check list. A store on disk, because the store in memory cannot hand
        // the file of the check to the export.
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        element("project.exportButton", in: app).tap()
        element("export.startButton", in: app).tap()
        let summary = element("export.checklist.summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 60))
        XCTAssertTrue(summary.label.hasPrefix("All checks passed"), summary.label)
        XCTAssertTrue(summary.label.contains("note"), summary.label)
        XCTAssertFalse(summary.label.lowercased().contains("warning"), summary.label)
        save("export-check-list-first-view")
        app.openDetails("export.checklist.toggle")
        XCTAssertTrue(app.staticTexts["Scan alignment checked by an older rule"].waitForExistence(timeout: 5))
        save("export-check-list-notes")
    }
}
