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

        // Start a reading: the sensor that shares nothing and logs every 5 minutes gets set up by itself.
        let slow = element("co2.start.sensor.Aranet4 2A7F1", in: app)
        XCTAssertTrue(slow.waitForExistence(timeout: 5))
        XCTAssertTrue(element("co2.start.sensor.Aranet4 12345", in: app).exists)
        let go = element("co2.start.go", in: app)
        // Xcode 27.1: a disabled toolbar button reads as enabled to the test, though it's greyed
        // and takes no tap. So the test taps it and checks that nothing starts.
        func startDoesNothing(_ reason: String) {
            go.tap()
            XCTAssertTrue(element("co2.start.cancel", in: app).exists, reason)
            XCTAssertFalse(element("co2.youCanGo", in: app).exists, reason)
        }
        startDoesNothing("no sensor chosen, nothing placed")
        slow.tap()
        XCTAssertTrue(slow.label.contains("no reading yet"), slow.label)
        // Nothing to tap: it starts sharing its readings by itself.
        let sharing = NSPredicate(format: "label CONTAINS %@", "ppm")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: sharing, evaluatedWith: slow)], timeout: 10), .completed, slow.label)
        XCTAssertFalse(element("co2.start.setupNotDone", in: app).exists)
        save("03-start-sensor-ready", of: app)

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

        // Running: one line says you can go, no countdown; the current reading shows, the chart grows.
        let youCanGo = element("co2.youCanGo", in: app)
        XCTAssertTrue(youCanGo.waitForExistence(timeout: 5))
        XCTAssertEqual(youCanGo.label, "You can go now: leave the sensor where it is and come back within 3 days to tap Stop.")
        XCTAssertTrue(element("co2.current", in: app).label.contains("ppm"), element("co2.current", in: app).label)
        save("05-you-can-go", of: app)
        // Enough page minutes for the log's spike to fall after the settle.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the session runs")], timeout: 15)
        XCTAssertTrue(element("co2.chart", in: app).exists)
        save("06-running-chart", of: app)
        element("co2.stop", in: app).tap()

        // Stopped: the log is read, the session is listed with its quality line.
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 10))
        let qualityPredicate = NSPredicate(format: "label CONTAINS %@", "minutes kept")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: qualityPredicate, evaluatedWith: past)], timeout: 10), .completed, past.label)
        XCTAssertTrue(past.label.contains("flagged: breath 4"), past.label)
        XCTAssertFalse(element("co2.youCanGo", in: app).exists)
        XCTAssertTrue(element("co2.start", in: app).exists, "a new reading can start")
        save("07-past-session", of: app)
        past.tap()

        let detail = element("co2.detail.quality", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.label.contains("minutes kept"), detail.label)
        XCTAssertTrue(element("co2.chart", in: app).exists)
        XCTAssertTrue(app.staticTexts["Not placed, 1.1 m up"].exists)
        save("08-session-chart", of: app)

        // Fresh air: say who was there, and the page answers with a result or says what's missing.
        let workOut = element("co2.air.workOut", in: app)
        scrollTo(workOut, in: app)
        XCTAssertTrue(workOut.exists)
        save("09-fresh-air-form", of: app)
        workOut.tap()
        let answers = ["co2.air.note", "co2.air.result.0", "co2.air.looksOff"].map { element($0, in: app) }
        let answered = NSPredicate { _, _ in answers.contains { $0.exists } }
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: answered, evaluatedWith: nil)], timeout: 30), .completed)
        save("10-fresh-air-answer", of: app)
        app.swipeDown()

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

    /// A reading long enough for the fit, but flat: the page refuses rather than give a guess as a number.
    func testALongFlatReadingGivesNoFreshAirNumber() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        let start = element("co2.start", in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        element("co2.start.notPlaced", in: app).tap()
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        element("co2.stop", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 15))
        let done = NSPredicate(format: "label CONTAINS %@", "minutes kept")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: done, evaluatedWith: element("co2.quality", in: app))], timeout: 15), .completed)
        past.tap()
        let workOut = element("co2.air.workOut", in: app)
        XCTAssertTrue(workOut.waitForExistence(timeout: 5))
        scrollTo(workOut, in: app)
        workOut.tap()
        // The stub's CO2 stays flat, and a flat line can't give a number: the page says so.
        let note = element("co2.air.note", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 30))
        XCTAssertTrue(note.label.contains("barely moved"), note.label)
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
        save("11-fresh-air-flat-reading", of: app)
    }

    /// A reading whose CO2 moves gives a number: fresh air shows, and the infection estimate waits behind
    /// its closed group, a band and never a percent.
    func testAMovingReadingShowsFreshAirAndKeepsTheEstimateClosed() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock", "-uiTestingCO2Moves"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        let start = element("co2.start", in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        element("co2.start.notPlaced", in: app).tap()
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        element("co2.stop", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 15))
        let done = NSPredicate(format: "label CONTAINS %@", "minutes kept")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: done, evaluatedWith: element("co2.quality", in: app))], timeout: 15), .completed)
        past.tap()
        let workOut = element("co2.air.workOut", in: app)
        XCTAssertTrue(workOut.waitForExistence(timeout: 5))
        scrollTo(workOut, in: app)
        workOut.tap()

        let result = element("co2.air.result.0", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 30), "the stub's curve should fit")
        XCTAssertFalse(element("co2.air.looksOff", in: app).exists)
        let beta = element("co2.air.beta", in: app)
        scrollTo(beta, in: app)
        XCTAssertTrue(beta.exists)

        // Closed: no band and no estimate anywhere on the screen.
        XCTAssertFalse(element("co2.air.risk", in: app).exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "in 100")).firstMatch.exists)
        save("12-fresh-air-beta-closed", of: app)

        beta.tap()
        let risk = element("co2.air.risk", in: app)
        XCTAssertTrue(risk.waitForExistence(timeout: 5))
        XCTAssertTrue(risk.label.contains("in 100"), risk.label)
        XCTAssertFalse(risk.label.contains("%"), risk.label)
        app.swipeUp()
        save("13-fresh-air-beta-open", of: app)
    }
}
