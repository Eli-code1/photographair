import XCTest

/// Task 82: the CO2 sensor row of the room screen and its sheet, with the stub scanner
/// (`-uiTestingAranetStub` lists two sensors in range and answers "Fetch history" with twelve
/// readings). Nothing reaches a real sensor.
@MainActor
final class CO2SensorUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    /// Screenshots go to SENSOR_SCREENSHOT_DIR when it is set (TEST_RUNNER_ in front of it on the xcodebuild side).
    private func save(_ name: String, of app: XCUIApplication) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SENSOR_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    func testTheRowOpensTheSheetAndATapChoosesTheSensor() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()

        let row = element("room.co2Sensor", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollTo(row, in: app)
        XCTAssertTrue(row.label.contains("CO2 sensor"), row.label)
        XCTAssertTrue(row.label.contains("None chosen"), row.label)
        XCTAssertFalse(element("room.co2FetchHistory", in: app).exists, "no history button without a sensor")
        row.tap()

        let first = element("room.co2Sensor.sheet.Aranet4 12345", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        save("sensor-sheet", of: app)
        XCTAssertTrue(first.label.contains("612 ppm"), first.label)
        let second = element("room.co2Sensor.sheet.Aranet4 2A7F1", in: app)
        XCTAssertTrue(second.exists)
        XCTAssertTrue(second.label.contains("845 ppm"), second.label)
        XCTAssertTrue(element("room.co2Sensor.sheet.none", in: app).exists)
        XCTAssertTrue(app.navigationBars["Sensors in range"].exists)
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(texts.contains { $0.lowercased().contains("bluetooth") }, "the sheet speaks of sensors, not of the radio: \(texts)")
        first.tap()

        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Aranet4 12345"), row.label)
        XCTAssertTrue(row.label.contains("612 ppm"), row.label)
        XCTAssertTrue(row.label.contains("2 min ago"), row.label)
        let fetch = element("room.co2FetchHistory", in: app)
        XCTAssertTrue(fetch.waitForExistence(timeout: 5))
        save("sensor-row-chosen", of: app)
        let history = element("room.co2History", in: app)
        XCTAssertTrue(history.exists)
        // The reading seen in passing counts already.
        XCTAssertTrue(history.label.hasPrefix("1 reading since"), history.label)
        fetch.tap()
        // The twelve of the log and the one seen in passing (two minutes old, so not one of the log's).
        let predicate = NSPredicate(format: "label BEGINSWITH %@", "13 readings since")
        let fetched = app.staticTexts.matching(identifier: "room.co2History").matching(predicate).firstMatch
        XCTAssertTrue(fetched.waitForExistence(timeout: 10), history.label)
        XCTAssertFalse(element("room.co2LogNotRead", in: app).exists)

        // The choice can be cleared again.
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(element("room.co2Sensor.sheet.done", in: app).waitForExistence(timeout: 5))
        let none = app.buttons["room.co2Sensor.sheet.none"]
        XCTAssertTrue(none.waitForExistence(timeout: 5))
        none.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("None chosen"), row.label)
    }
}
