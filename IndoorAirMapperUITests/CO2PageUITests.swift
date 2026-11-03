import XCTest

/// Task 89: the room's CO2 page with the stub scanner (`-uiTestingAranetStub`: two sensors in
/// range, one logging every 5 minutes; a log with a breath spike) on the fast clock
/// (`-uiTestingCO2FastClock`: a second is a minute). Start a reading, the settle shown, Stop, the
/// session in the list, its chart. Nothing reaches a real sensor.
@MainActor
final class CO2PageUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// A room with no scan is Not placed by itself, with nothing to choose.
    private func chooseNotPlaced(in app: XCUIApplication) {
        let notPlaced = element("co2.start.notPlaced", in: app)
        if notPlaced.exists { notPlaced.tap() }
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
        // What Start needs and what can stay empty, on the fields themselves.
        XCTAssertTrue(app.staticTexts["Sensor (required)"].exists)
        // No scan here: nothing to choose about where it sits, and the sheet says what a scan would add.
        XCTAssertFalse(app.staticTexts["Where it sits (required)"].exists)
        XCTAssertFalse(element("co2.start.placeWithCamera", in: app).exists)
        XCTAssertFalse(element("co2.start.notPlaced", in: app).exists)
        XCTAssertTrue(app.staticTexts["Height (optional)"].exists)
        let go = element("co2.start.go", in: app)
        // Xcode 27.1: a disabled toolbar button reads as enabled to the test, though it's greyed
        // and takes no tap. So the test taps it and checks that nothing starts.
        func startDoesNothing(_ reason: String) {
            go.tap()
            XCTAssertTrue(element("co2.start.cancel", in: app).exists, reason)
            XCTAssertFalse(element("co2.youCanGo", in: app).exists, reason)
        }
        startDoesNothing("no sensor chosen")
        slow.tap()
        XCTAssertTrue(slow.label.contains("no reading yet"), slow.label)
        // Nothing to tap: it starts sharing its readings by itself.
        let sharing = NSPredicate(format: "label CONTAINS %@", "ppm")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: sharing, evaluatedWith: slow)], timeout: 10), .completed, slow.label)
        XCTAssertFalse(element("co2.start.setupNotDone", in: app).exists)
        save("03-start-sensor-ready", of: app)

        element("co2.start.sensor.Aranet4 12345", in: app).tap()
        let height = element("co2.start.height", in: app)
        height.tap()
        height.typeText("1.1")
        save("04-start-filled", of: app)
        // iOS 27 shows the number pad as a small popover; a tap outside it only closes it, so close
        // it first (on the sheet's title) and then tap Start.
        app.staticTexts["Start a Reading"].firstMatch.tap()
        go.tap()

        // Running: one line says you can go, no countdown; the current reading shows, the chart grows.
        let youCanGo = element("co2.youCanGo", in: app)
        XCTAssertTrue(youCanGo.waitForExistence(timeout: 5))
        XCTAssertTrue(youCanGo.label.lowercased().contains("leave the sensor where it is and come back by "), youCanGo.label)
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
        XCTAssertTrue(waitForMinutesIn(past, timeout: 10), past.label)
        XCTAssertFalse(past.label.contains("flagged"), "no counts on the row: \(past.label)")
        XCTAssertFalse(element("co2.readLog.0", in: app).exists, "nothing to tap for a log")
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)
        XCTAssertFalse(element("co2.youCanGo", in: app).exists)
        XCTAssertTrue(element("co2.start", in: app).exists, "a new reading can start")
        save("07-past-session", of: app)
        past.tap()

        let detail = element("co2.detail.quality", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "4 minutes left out: someone breathed on the sensor.")
        XCTAssertTrue(element("co2.chart", in: app).exists)
        XCTAssertTrue(app.staticTexts["Not placed, 1.1 m up"].exists)
        save("08-session-chart", of: app)

        // Fresh air: this reading can't give it, so one plain line takes the place of the form.
        let whyNot = element("co2.air.whyNot", in: app)
        scrollTo(whyNot, in: app)
        XCTAssertTrue(whyNot.exists)
        XCTAssertTrue(whyNot.label.hasPrefix("Read "), whyNot.label)
        XCTAssertFalse(element("co2.air.workOut", in: app).exists)
        XCTAssertFalse(element("co2.air.peopleAtStart", in: app).exists)
        save("09-fresh-air-why-not", of: app)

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

    /// The log is in: the row says the reading's length, not that it waits for its minutes.
    private func waitForMinutesIn(_ row: XCUIElement, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label MATCHES %@ AND NOT (label CONTAINS %@)", ".*[0-9] (min|h).*", "to bring in this reading's minutes")
        return XCTWaiter.wait(for: [expectation(for: predicate, evaluatedWith: row)], timeout: timeout) == .completed
    }

    private func openCO2Page(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock"] + extra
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
        XCTAssertTrue(element("co2.start", in: app).waitForExistence(timeout: 5))
        return app
    }

    /// Build 75: a sensor still reading in another room. The project's row says so, the sheet names
    /// the room, and stopping that one keeps its reading on its own page.
    func testASensorStillReadingInAnotherRoomIsStoppedAndKeptWhenStartingHere() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.tap()
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))

        // Back to the project: the page, then the room.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("room.co2", in: app).waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let readingRoom = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(readingRoom.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForLabelContaining(readingRoom, "CO2: Reading now", timeout: 5), readingRoom.label)
        let otherRoom = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertFalse(otherRoom.label.contains("CO2: Reading now"), otherRoom.label)

        otherRoom.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        element("co2.start", in: app).tap()
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.tap()
        let line = element("co2.start.readingElsewhere", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertEqual(line.label, "This sensor is still reading in HVAC Candidate Test Room. Stopping it keeps its readings.")
        XCTAssertTrue(element("co2.start.chooseWhereFirst", in: app).exists)
        // Xcode 27.1: a disabled toolbar button reads as enabled to the test, so it taps and checks.
        func startDoesNothing(_ reason: String) {
            element("co2.start.go", in: app).tap()
            XCTAssertTrue(element("co2.start.cancel", in: app).exists, reason)
            XCTAssertFalse(element("co2.youCanGo", in: app).exists, reason)
        }
        startDoesNothing("nothing placed")
        let offer = element("co2.start.stopElsewhere", in: app)
        XCTAssertEqual(offer.label, "Stop That One and Start Here")
        XCTAssertFalse(offer.isEnabled, "where it sits comes first")
        chooseNotPlaced(in: app)
        XCTAssertTrue(offer.isEnabled)
        startDoesNothing("the other reading still holds the sensor")
        save("co2-reading-elsewhere", of: app)
        offer.tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 15))

        // The other room: its reading is stopped and kept, its log read.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(readingRoom.waitForExistence(timeout: 5))
        readingRoom.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitForExistence(timeout: 5), "the stopped reading is kept")
        XCTAssertFalse(element("co2.youCanGo", in: app).exists)
        XCTAssertFalse(element("co2.readLog.0", in: app).exists, "its log was read when it stopped")
    }

    private func waitForLabelContaining(_ element: XCUIElement, _ text: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        return XCTWaiter.wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout) == .completed
    }

    /// Build 78: a room without a saved map: no choice about the place, and it starts Not placed.
    func testARoomThatCannotPlaceHasNoChoiceAndStartsNotPlaced() {
        let app = openCO2Page()
        element("co2.start", in: app).tap()
        let reason = element("co2.start.placeNeedsScan", in: app)
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        // This room has its size from a scan, so only the place needs a new one.
        XCTAssertEqual(reason.label, "Mark the sensor's place after a new scan of this room.")
        XCTAssertFalse(element("co2.start.placeFooter", in: app).exists)
        XCTAssertFalse(element("co2.start.placeWithCamera", in: app).exists)
        XCTAssertFalse(element("co2.start.notPlaced", in: app).exists)
        save("18-place-needs-scan", of: app)
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Not placed"].waitForExistence(timeout: 5))
    }

    /// Build 78: a room the camera can place in keeps the ordinary footer.
    func testAPlaceButtonThatIsOnKeepsTheOrdinaryFooter() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: app).tap()
        XCTAssertTrue(element("co2.start.placeFooter", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("co2.start.placeNeedsScan", in: app).exists)
    }

    /// Build 75: when placing can't happen the sheet comes back with its one line and Not placed, so
    /// Start works. In the simulator there's neither a session nor a map to come back with.
    func testPlacingThatCannotHappenComesBackNotPlacedAndStartWorks() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        element("co2.start.placeWithCamera", in: app).tap()
        let line = element("co2.start.couldNotPlace", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.label, "The iPad couldn't confirm its place in the room, so the sensor stays not placed. You can still start the reading.")
        save("17-could-not-place", of: app)
        element("co2.start.go", in: app).tap()
        let youCanGo = element("co2.youCanGo", in: app)
        XCTAssertTrue(youCanGo.waitForExistence(timeout: 5))
    }

    /// A sensor placed earlier keeps that place when placing it again can't happen, and the reading
    /// starts as placed. In the simulator there's neither a session nor a map to come back with.
    func testAFailedPlaceAgainKeepsTheEarlierPlace() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack", "-uiTestingCO2AlreadyPlaced"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        let place = element("co2.start.placeWithCamera", in: app)
        XCTAssertTrue(place.label.contains("Place Again"), place.label)
        XCTAssertTrue(place.label.contains("Placed with the camera"), place.label)
        place.tap()
        let line = element("co2.start.couldNotPlace", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.label, "The iPad couldn't confirm its place in the room, so the sensor keeps the place you marked before. You can still start the reading.")
        XCTAssertTrue(place.label.contains("Placed with the camera"), place.label)
        save("18-place-again-failed", of: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        let placed = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Placed with the camera")).firstMatch
        XCTAssertTrue(placed.waitForExistence(timeout: 5), "the running reading has the earlier place")
    }

    /// Build 75: the running line about fresh air, the past row's offer, and the air line once answered.
    func testFreshAirIsEasyToFind() {
        let app = openCO2Page(["-uiTestingCO2Moves", "-uiTestingPeopleLeftMinutesAgo", String(CO2MovesPeople.minutesAfterLeaving)])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        let hint = element("co2.runningAirHint", in: app)
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertEqual(hint.label, "After 40 minutes or more with people coming or going, the app can work out the room's fresh air.")
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        element("co2.stop", in: app).tap()
        // It can give the fresh air, so it opens by itself.
        XCTAssertTrue(element("co2.air.workOut", in: app).waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 15))
        let offered = NSPredicate(format: "label CONTAINS %@", "Fresh air: tap to work it out")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: offered, evaluatedWith: past)], timeout: 15), .completed, past.label)
        save("18-fresh-air-offered", of: app)

        past.tap()
        let workOut = element("co2.air.workOut", in: app)
        XCTAssertTrue(workOut.waitForExistence(timeout: 5))
        // A rise alone gives no number, so the people in the stub's curve are entered.
        let peopleAtStart = element("co2.air.peopleAtStart", in: app)
        scrollTo(peopleAtStart, in: app)
        let more = peopleAtStart.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Increment")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        for _ in 1..<CO2MovesPeople.inTheRoom { more.tap() }
        let addPeople = element("co2.air.addPeople", in: app)
        scrollTo(addPeople, in: app)
        addPeople.tap()
        XCTAssertTrue(element("co2.air.people", in: app).waitForExistence(timeout: 5))
        scrollTo(workOut, in: app)
        workOut.tap()
        XCTAssertTrue(element("co2.air.result.0", in: app).waitForExistence(timeout: 30), "the stub's curve should fit")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let answered = NSPredicate(format: "label CONTAINS %@", "air changes an hour")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: answered, evaluatedWith: past)], timeout: 5), .completed, past.label)
        XCTAssertFalse(past.label.contains("tap to work it out"), past.label)
        save("19-fresh-air-answered", of: app)
    }

    /// The running page says what the reading still needs: nothing new at first, then what to do about a flat
    /// line (the stub's announcements stay flat), then, once the log read on opening the page brings in
    /// a curve that moved, that the fresh air can be tried.
    func testTheRunningPageSaysWhatTheReadingStillNeeds() {
        let app = openCO2Page(["-uiTestingCO2Moves"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()

        // The first minutes: the usual hint, and no line about what's missing.
        XCTAssertTrue(element("co2.runningAirHint", in: app).waitForExistence(timeout: 5))
        let coach = element("co2.coach", in: app)
        XCTAssertFalse(coach.exists)

        // A second is a minute here: the fit's 30 minutes after the settle.
        XCTAssertTrue(coach.waitForExistence(timeout: 90))
        XCTAssertTrue(coach.label.hasPrefix("Have someone come in or leave for 15 minutes: CO2 has barely moved"), coach.label)
        XCTAssertFalse(element("co2.runningAirHint", in: app).exists)
        XCTAssertFalse(app.buttons["co2.coach"].exists, "status is never a button")
        save("20-coach-barely-moved", of: app)

        // Leaving the page and opening it again reads the log, as coming back to the front does.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(waitForLabel(element("co2.coach", in: app), startingWith: "When you stop, you can try working out the fresh air", timeout: 20), element("co2.coach", in: app).label)
        XCTAssertFalse(app.staticTexts["co2.runningAirHint"].exists)
        save("21-coach-can-try", of: app)

        element("co2.stop", in: app).tap()
        XCTAssertTrue(element("co2.air.workOut", in: app).waitForExistence(timeout: 15), "it can give the fresh air, so it opens by itself")
        XCTAssertFalse(element("co2.coach", in: app).exists, "the line belongs to a running reading")
    }

    /// Build 75: the page opening again during a reading reads the log quietly. Its failure says
    /// nothing, and Stop still reads the log.
    func testAQuietReadThatFailsSaysNothingAndStopStillReadsTheLog() {
        let app = openCO2Page(["-uiTestingAranetLogFails", "1"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 8)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists, "a quiet read stays quiet")
        element("co2.stop", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 10), past.label)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)
    }

    /// A log that can't be read at Stop waits, with nothing to tap, and comes in by itself when the
    /// sensor is heard again (a few seconds on the fast clock).
    func testALogThatCouldNotBeReadComesInByItself() {
        let app = openCO2Page(["-uiTestingAranetLogFails", "1"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        element("co2.stop", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 10))
        XCTAssertFalse(element("co2.readLog.0", in: app).exists, "nothing to tap")
        XCTAssertFalse(element("co2.logNotRead", in: app).exists, "no line telling the person to tap something that isn't there")
        XCTAssertTrue(waitForMinutesIn(past, timeout: 30), past.label)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)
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
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        element("co2.stop", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 15), past.label)
        XCTAssertFalse(past.label.contains("Fresh air"), "it can't work, so it isn't offered: \(past.label)")
        past.tap()
        // The stub's CO2 stays flat, and a flat line can't give a number: the page says so, with no form.
        let whyNot = element("co2.air.whyNot", in: app)
        XCTAssertTrue(whyNot.waitForExistence(timeout: 5))
        XCTAssertEqual(whyNot.label, "Read again while people come in or leave: CO2 barely moved in this one.")
        XCTAssertFalse(element("co2.air.workOut", in: app).exists)
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
        save("11-fresh-air-flat-reading", of: app)
    }

    /// A reading whose CO2 moves gives a number: fresh air shows, and the infection estimate waits behind
    /// its closed group, a band and never a percent.
    func testAMovingReadingShowsFreshAirAndKeepsTheEstimateClosed() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock", "-uiTestingCO2Moves", "-uiTestingPeopleLeftMinutesAgo", String(CO2MovesPeople.minutesAfterLeaving)]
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
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        element("co2.stop", in: app).tap()
        // It can give the fresh air, so it opens by itself.
        let workOut = element("co2.air.workOut", in: app)
        XCTAssertTrue(workOut.waitForExistence(timeout: 15))
        let past = element("co2.pastSession.0", in: app)

        // Who was in the room: a rise alone can't give a number, so the test enters people leaving. The
        // new row starts at nobody; its time moves back to when the stub's curve has them leave.
        let peopleAtStart = element("co2.air.peopleAtStart", in: app)
        scrollTo(peopleAtStart, in: app)
        let more = peopleAtStart.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Increment")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        for _ in 1..<CO2MovesPeople.inTheRoom { more.tap() }
        let addPeople = element("co2.air.addPeople", in: app)
        scrollTo(addPeople, in: app)
        addPeople.tap()
        XCTAssertTrue(element("co2.air.people", in: app).waitForExistence(timeout: 5))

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
        // The group opens below the screen's edge, and a list only builds rows it can show.
        app.swipeUp()
        let risk = element("co2.air.risk", in: app)
        XCTAssertTrue(risk.waitForExistence(timeout: 5))
        XCTAssertTrue(risk.label.contains("in 100"), risk.label)
        XCTAssertFalse(risk.label.contains("%"), risk.label)
        app.swipeUp()
        save("13-fresh-air-beta-open", of: app)

        // An air cleaner ran: the fresh air stays with a line under it, and no estimate is made.
        let cleaner = element("co2.air.cleaner", in: app)
        for _ in 0..<8 where !(cleaner.exists && cleaner.isHittable) { app.swipeDown() }
        XCTAssertEqual(cleaner.value as? String, "0")
        cleaner.switches.firstMatch.tap()
        XCTAssertEqual(cleaner.value as? String, "1")
        scrollTo(workOut, in: app)
        workOut.tap()
        let cleanerLine = element("co2.air.cleanerLine", in: app)
        scrollTo(cleanerLine, in: app)
        XCTAssertTrue(cleanerLine.waitForExistence(timeout: 30))
        XCTAssertEqual(cleanerLine.label, "An air cleaner removes particles but not CO2, so this number leaves out what it cleans.")
        XCTAssertTrue(result.exists)
        XCTAssertFalse(beta.exists)
        XCTAssertFalse(element("co2.air.risk", in: app).exists)
        save("14-fresh-air-air-cleaner", of: app)

        // Reopened, the toggle shows what was saved.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(past.waitForExistence(timeout: 5))
        past.tap()
        XCTAssertTrue(workOut.waitForExistence(timeout: 5))
        for _ in 0..<8 where !(cleaner.exists && cleaner.isHittable) { app.swipeUp() }
        XCTAssertEqual(cleaner.value as? String, "1")
        save("15-fresh-air-air-cleaner-reopened", of: app)
    }

    /// The log has to come off a sensor before its interval changes. While it won't, setup stays not
    /// done with Try again, Smart Home still turns on, and a finished reading waits for its log. The
    /// download that works keeps that reading's minutes. A store with files, so the saved log can be
    /// looked for afterwards.
    func testASensorsLogComesOffBeforeItsIntervalChangesAndKeepsAWaitingReading() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock", "-uiTestingAranetLogFails", "3"]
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

        // First failure: not set up, though it now shares its readings.
        let slow = element("co2.start.sensor.Aranet4 2A7F1", in: app)
        XCTAssertTrue(slow.waitForExistence(timeout: 5))
        slow.tap()
        let notDone = element("co2.start.setupNotDone", in: app)
        XCTAssertTrue(notDone.waitForExistence(timeout: 10))
        XCTAssertEqual(notDone.label, "The sensor didn't get set up this time: stay within a few meters of it and tap Try again.")
        XCTAssertTrue(slow.label.contains("ppm"), slow.label)
        save("16-setup-log-failed", of: app)

        // Second failure: Try again runs it once more and ends the same way.
        // The stub's "getting ready" line lasts a second, too short to look for. If this try didn't run,
        // the failures left over would break the steps below.
        element("co2.start.tryAgain", in: app).tap()
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the second try runs")], timeout: 3)
        XCTAssertTrue(notDone.waitForExistence(timeout: 10))

        // A reading on it, whose own log also fails (the third): it waits.
        chooseNotPlaced(in: app)
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 10)
        element("co2.stop", in: app).tap()
        let readLog = element("co2.readLog.0", in: app)
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(readLog.exists)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)

        // The sheet again, the sensor chosen by itself: the download works and the reading gets its minutes.
        start.tap()
        XCTAssertTrue(element("co2.start.cancel", in: app).waitForExistence(timeout: 5))
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the setup runs")], timeout: 3)
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: gone, evaluatedWith: element("co2.start.gettingReady", in: app))], timeout: 10), .completed)
        XCTAssertFalse(notDone.exists)
        save("17-setup-after-the-log-came-off", of: app)
        element("co2.start.cancel", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 10), past.label)
        XCTAssertFalse(readLog.exists)
        save("18-waiting-reading-kept", of: app)
    }
}

/// `CO2MovingTestCurve` in the package, which the UI tests can't import.
private enum CO2MovesPeople {
    static let inTheRoom = 20
    static let minutesAfterLeaving = 25
}
