import XCTest

/// Task 89: the room's CO2 page with the stub scanner (`-uiTestingAranetStub`: two sensors in
/// range, one logging every 5 minutes; a log with a breath spike) on the fast clock
/// (`-uiTestingCO2FastClock`: a second is a minute). Start a reading, the settle shown, Stop, the
/// session in the list with its quality line, its chart. Nothing reaches a real sensor.
@MainActor
final class CO2PageUITests: XCTestCase {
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

    /// Waits until the element's label starts with `prefix`.
    private func waitForLabel(_ element: XCUIElement, startingWith prefix: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label BEGINSWITH %@", prefix)
        return XCTWaiter.wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout) == .completed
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

    func testAGuidedReadingStartsSettlesStopsAndIsListedWithItsQualityAndChart() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()

        // The room screen: one CO2 row, no loose Fetch history.
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollTo(row, in: app)
        XCTAssertTrue(row.label.contains("CO2"), row.label)
        XCTAssertTrue(row.label.contains("None yet"), row.label)
        XCTAssertFalse(app.buttons["Fetch history"].exists)
        XCTAssertFalse(element("room.co2FetchHistory", in: app).exists)
        save("01-room-co2-row", of: app)
        row.tap()

        // The page: its one line, nothing yet.
        let line = element("co2.pageLine", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.label, "CO2 shows how breath and fresh air move in the room. It doesn't show where viruses are.")
        XCTAssertTrue(element("co2.noPastReadings", in: app).exists)
        save("02-co2-page-empty", of: app)
        element("co2.start", in: app).tap()

        // Start a reading: the sensor that logs every 5 minutes gets "Set to 1 minute".
        let slow = element("co2.start.sensor.Aranet4 2A7F1", in: app)
        XCTAssertTrue(slow.waitForExistence(timeout: 5))
        XCTAssertTrue(element("co2.start.sensor.Aranet4 12345", in: app).exists)
        let go = element("co2.start.go", in: app)
        // Xcode 27.1: a disabled toolbar button reads as enabled to the test, though it's greyed
        // and takes no tap. So the test taps it and checks that nothing starts.
        func startDoesNothing(_ reason: String) {
            go.tap()
            XCTAssertTrue(element("co2.start.cancel", in: app).exists, reason)
            XCTAssertFalse(element("co2.settle", in: app).exists, reason)
        }
        startDoesNothing("no sensor chosen, nothing placed")
        slow.tap()
        let offer = element("co2.start.intervalOffer", in: app)
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        XCTAssertTrue(offer.label.contains("every 5 minutes"), offer.label)
        save("03-start-interval-offer", of: app)
        element("co2.start.setInterval", in: app).tap()
        let note = element("co2.start.intervalNote", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.label, "The sensor saves a reading every minute now.")
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))

        element("co2.start.sensor.Aranet4 12345", in: app).tap()
        startDoesNothing("nothing placed yet")
        // Xcode 27.1 reads a greyed button as enabled, so the test taps it: the simulator has no scan
        // to place in, so nothing opens and the sheet stays as it was.
        element("co2.start.placeWithCamera", in: app).tap()
        XCTAssertTrue(element("co2.start.cancel", in: app).exists, "the simulator has no scan to place in")
        XCTAssertTrue(element("co2.start.notPlaced", in: app).exists, "the simulator has no scan to place in")
        element("co2.start.notPlaced", in: app).tap()
        let height = element("co2.start.height", in: app)
        height.tap()
        height.typeText("1.1")
        save("04-start-filled", of: app)
        // iOS 27 shows the number pad as a small popover; a tap outside it only closes it, so close
        // it first (on the sheet's title) and then tap Start.
        app.staticTexts["Start a reading"].firstMatch.tap()
        go.tap()

        // Running: the settle counts down, the current reading shows, the chart grows.
        let settle = element("co2.settle", in: app)
        XCTAssertTrue(settle.waitForExistence(timeout: 5))
        XCTAssertTrue(settle.label.hasPrefix("Settling for"), settle.label)
        XCTAssertTrue(element("co2.current", in: app).label.contains("ppm"), element("co2.current", in: app).label)
        save("05-settling", of: app)
        XCTAssertTrue(waitForLabel(settle, startingWith: "Reading:", timeout: 15), settle.label)
        // Ten more page minutes, so the log's spike falls after the settle.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the session runs")], timeout: 10)
        XCTAssertTrue(element("co2.chart", in: app).exists)
        save("06-running-chart", of: app)
        element("co2.stop", in: app).tap()

        // Stopped: the log is read, the session is listed with its quality line.
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 10))
        let qualityPredicate = NSPredicate(format: "label CONTAINS %@", "minutes kept")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: qualityPredicate, evaluatedWith: past)], timeout: 10), .completed, past.label)
        XCTAssertTrue(past.label.contains("flagged: breath 4"), past.label)
        XCTAssertFalse(element("co2.settle", in: app).exists)
        XCTAssertTrue(element("co2.start", in: app).exists, "a new reading can start")
        save("07-past-session", of: app)
        past.tap()

        let detail = element("co2.detail.quality", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.label.contains("minutes kept"), detail.label)
        XCTAssertTrue(element("co2.chart", in: app).exists)
        XCTAssertTrue(app.staticTexts["Not placed, 1.1 m up"].exists)
        save("08-session-chart", of: app)

        // No screen text names the radio or speaks of viruses beyond the page's line.
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(texts.contains { $0.lowercased().contains("bluetooth") }, "\(texts)")
        XCTAssertFalse(texts.contains { $0.lowercased().contains("virus") }, "\(texts)")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        scrollTo(row, in: app)
        XCTAssertTrue(row.label.contains("1 reading"), row.label)
    }
}
