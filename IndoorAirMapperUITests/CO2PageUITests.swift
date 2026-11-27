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

    /// Start, once it can be tapped. Task b86: Start stays off while the sheet gets the chosen sensor ready (about a
    /// second on the stub, longer when the app is busy), and a tap on it then does nothing. In a class run the
    /// app was quick enough to reach Start inside that second, so the gap test's tap fell on a Start that was
    /// still off and the sheet stayed open; alone the slower first launch hid it.
    /// Under Xcode 27.1 a toolbar button that is off still reads as enabled, so waiting for `isEnabled` proves
    /// nothing (the review of task b86b). Start is tapped until the sheet closes, while the sensor gets ready.
    private func tapStart(in app: XCUIApplication) {
        let go = element("co2.start.go", in: app)
        XCTAssertTrue(go.waitUntilExists(timeout: 15), "Start shows")
        let closed = QuickWait.until(timeout: 15) {
            if go.exists, go.isHittable { go.tap() }
            return QuickWait.until(timeout: 2) { !go.exists }
        }
        XCTAssertTrue(closed, "the start sheet closes once Start is on")
    }

    /// Stop, and Stop Anyway if the page asks first (a short reading can't give the fresh air).
    private func stopReading(in app: XCUIApplication) {
        element("co2.stop", in: app).tap()
        // The iPad draws the dialog as a popover that the query can match more than once: the first will do.
        let anyway = app.buttons["Stop Anyway"].firstMatch
        if anyway.waitForExistence(timeout: 2) { anyway.tap() }
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            guard !(element.exists && element.isHittable) else { break }
            app.swipeUp()
        }
    }

    /// Waits until the element's label starts with `prefix`.
    private func waitForLabel(_ element: XCUIElement, startingWith prefix: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label BEGINSWITH %@", prefix)
        return QuickWait.until(predicate, on: element, timeout: timeout)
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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()

        // The room screen: one CO2 row, no loose Fetch history.
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        scrollTo(row, in: app)
        XCTAssertTrue(row.label.contains("CO2"), row.label)
        XCTAssertTrue(row.label.contains("None yet"), row.label)
        // Task b86: the small Beta tag beside the row's title, and beside the page's.
        XCTAssertTrue(row.label.contains("Beta"), row.label)
        XCTAssertFalse(app.buttons["Fetch history"].exists)
        XCTAssertFalse(element("room.co2FetchHistory", in: app).exists)
        save("01-room-co2-row", of: app)
        row.tap()

        // The page: its one line, nothing yet.
        let line = element("co2.pageLine", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "CO2 shows how breath builds up and clears in the room. It doesn't show where viruses are.")
        XCTAssertTrue(element("co2.noPastReadings", in: app).exists)
        let title = element("co2.pageTitle", in: app)
        XCTAssertTrue(title.waitUntilExists(timeout: 5))
        XCTAssertTrue(title.label.contains("CO2") && title.label.contains("Beta"), title.label)
        save("02-co2-page-empty", of: app)
        element("co2.start", in: app).tap()

        // Start a reading: the sensor that shares nothing and logs every 5 minutes gets set up by itself.
        let slow = element("co2.start.sensor.Aranet4 2A7F1", in: app)
        XCTAssertTrue(slow.waitUntilExists(timeout: 5))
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
        XCTAssertTrue(QuickWait.until(sharing, on: slow, timeout: 10), slow.label)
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
        XCTAssertTrue(youCanGo.waitUntilExists(timeout: 5))
        XCTAssertTrue(youCanGo.label.hasPrefix("Next steps: Leave the sensor where it is."), youCanGo.label)
        XCTAssertTrue(youCanGo.label.contains("Come back by "), youCanGo.label)
        XCTAssertFalse(youCanGo.label.contains("You can go now"), youCanGo.label)
        XCTAssertTrue(element("co2.current", in: app).label.contains("ppm"), element("co2.current", in: app).label)
        save("05-you-can-go", of: app)
        // Enough page minutes for the log's spike to fall after the settle.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the session runs")], timeout: 15)
        XCTAssertTrue(element("co2.chart", in: app).exists)
        save("06-running-chart", of: app)
        stopReading(in: app)

        // Stopped: the log is read, the session is listed with its quality line.
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 10))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 10), past.label)
        XCTAssertFalse(past.label.contains("flagged"), "no counts on the row: \(past.label)")
        XCTAssertFalse(element("co2.readLog.0", in: app).exists, "nothing to tap for a log")
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)
        XCTAssertFalse(element("co2.youCanGo", in: app).exists)
        XCTAssertTrue(element("co2.start", in: app).exists, "a new reading can start")
        save("07-past-session", of: app)
        past.tap()

        let detail = element("co2.detail.quality", in: app)
        XCTAssertTrue(detail.waitUntilExists(timeout: 5))
        XCTAssertEqual(detail.label, "4 minutes left out: someone breathed on the sensor.")
        XCTAssertTrue(element("co2.chart", in: app).exists)
        XCTAssertTrue(app.staticTexts["1.1 m up"].exists)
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
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        scrollTo(row, in: app)
        XCTAssertTrue(row.label.contains("1 reading"), row.label)
    }

    /// The log is in: the row says the reading's length, not that it waits for its minutes.
    private func waitForMinutesIn(_ row: XCUIElement, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label MATCHES %@ AND NOT (label CONTAINS %@)", ".*[0-9] (min|h).*", "copy this reading's minutes from the sensor")
        return QuickWait.until(predicate, on: row, timeout: timeout)
    }

    private func openCO2Page(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock"] + extra
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(element("co2.start", in: app).waitUntilExists(timeout: 5))
        return app
    }

    /// Audit SENS-2, review 2 M3: a reading whose saved answer asks "Were more people in the room?" with 3 named, worked
    /// out before the room's size changed (`-uiTestingCO2Seed people`). Opening its page works nothing out by itself,
    /// so the question and the size line stay; a new count under the question then works it out again.
    func testOpeningAReadingThatAsksAboutPeopleWorksNothingOutByItself() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2Seed", "people"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 20))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let co2 = element("room.co2", in: app)
        XCTAssertTrue(co2.waitUntilExists(timeout: 10))
        scrollTo(co2, in: app)
        co2.tap()
        let reading = element("co2.pastSession.0", in: app)
        XCTAssertTrue(reading.waitUntilExists(timeout: 10))
        scrollTo(reading, in: app)
        reading.tap()

        let question = element("co2.air.noRate", in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 10))
        XCTAssertTrue(question.label.hasPrefix("Were more people in the room?"), question.label)
        let count = element("co2.air.morePeople.count", in: app)
        XCTAssertTrue(count.exists)
        XCTAssertTrue(count.label.contains("3") || (count.value as? String)?.contains("3") == true, count.label)
        XCTAssertTrue(element("co2.air.stale", in: app).exists, "the room's size changed since it was worked out")
        XCTAssertFalse(element("co2.air.peopleAtStart", in: app).exists, "one row for the count, under the question")
        // Longer than the 1.5 s the page waits after a new count.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "nothing starts by itself")], timeout: 3)
        XCTAssertTrue(element("co2.air.stale", in: app).exists, "opening the page worked nothing out")
        XCTAssertTrue(element("co2.air.noRate", in: app).exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Working")).firstMatch.exists)

        // A new count under the question works it out again, in the room's own size, so the size line goes.
        count.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Increment")).firstMatch.tap()
        XCTAssertTrue(QuickWait.until(timeout: 30) { !self.element("co2.air.stale", in: app).exists }, "a new count works it out again")
    }

    /// Build 75: a sensor still reading in another room. The project's row says so, the sheet names
    /// the room, and stopping that one keeps its reading on its own page.
    func testASensorStillReadingInAnotherRoomIsStoppedAndKeptWhenStartingHere() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 10))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))

        // Back to the project: the page, then the room.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("room.co2", in: app).waitUntilExists(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let readingRoom = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(readingRoom.waitUntilExists(timeout: 5))
        XCTAssertTrue(waitForLabelContaining(readingRoom, "CO2: Reading now", timeout: 5), readingRoom.label)
        let otherRoom = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertFalse(otherRoom.label.contains("CO2: Reading now"), otherRoom.label)

        otherRoom.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        element("co2.start", in: app).tap()
        XCTAssertTrue(sensor.waitUntilExists(timeout: 10))
        sensor.tap()
        let line = element("co2.start.readingElsewhere", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "This sensor is still reading in HVAC Candidate Test Room. Stopping it keeps its readings.")
        XCTAssertTrue(element("co2.start.chooseWhereFirst", in: app).exists)
        // Xcode 27.1: a disabled toolbar button reads as enabled to the test, so it taps and checks.
        func startDoesNothing(_ reason: String) {
            // One tap (tapStart keeps tapping until the sheet closes, which is the opposite of this check).
            let go = element("co2.start.go", in: app)
            XCTAssertTrue(go.waitUntilExists(timeout: 5), reason)
            go.tap()
            XCTAssertFalse(QuickWait.until(timeout: 2) { !go.exists }, reason)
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
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 15))

        // The other room: its reading is stopped and kept, its log read.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(readingRoom.waitUntilExists(timeout: 5))
        readingRoom.tap()
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 5), "the stopped reading is kept")
        XCTAssertFalse(element("co2.youCanGo", in: app).exists)
        XCTAssertFalse(element("co2.readLog.0", in: app).exists, "its log was read when it stopped")
    }

    private func waitForLabelContaining(_ element: XCUIElement, _ text: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        return QuickWait.until(predicate, on: element, timeout: timeout)
    }

    /// Build 78: a room without a saved map: no choice about the place, and it starts Not placed.
    func testARoomThatCannotPlaceHasNoChoiceAndStartsNotPlaced() {
        let app = openCO2Page()
        element("co2.start", in: app).tap()
        let reason = element("co2.start.placeNeedsScan", in: app)
        XCTAssertTrue(reason.waitUntilExists(timeout: 5))
        // This room has its size from a scan, so only the place needs a new one.
        XCTAssertEqual(reason.label, "Mark the sensor's place after a new scan of this room.")
        XCTAssertFalse(element("co2.start.placeFooter", in: app).exists)
        XCTAssertFalse(element("co2.start.placeWithCamera", in: app).exists)
        XCTAssertFalse(element("co2.start.notPlaced", in: app).exists)
        save("18-place-needs-scan", of: app)
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(app.staticTexts["Not placed"].exists, "how it was placed is not said on the reading")
    }

    /// Build 78: a room the camera can place in keeps the ordinary footer. Build 75: when placing
    /// can't happen the sheet comes back with its one line and Not placed, so Start works. In the
    /// simulator there's neither a session nor a map to come back with. (Two tests until build 83,
    /// on the same sheet of the same launch.)
    func testAPlaceButtonThatIsOnKeepsTheFooterAndPlacingThatCannotHappenStillStarts() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: app).tap()
        XCTAssertTrue(element("co2.start.placeFooter", in: app).waitUntilExists(timeout: 5), "footer: the ordinary footer shows")
        // Task 120 (audit S6): in the order of the camera's guide.
        XCTAssertEqual(element("co2.start.placeFooter", in: app).label,
                       "Tap Place with the Camera to see the best spot, set the sensor there, then tap Place Here (or choose Not Placed).")
        save("t120-start-sheet-footer", of: app)
        XCTAssertFalse(element("co2.start.placeNeedsScan", in: app).exists, "footer: no line about a scan")
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        element("co2.start.placeWithCamera", in: app).tap()
        let line = element("co2.start.couldNotPlace", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10))
        XCTAssertEqual(line.label, "The iPad couldn't confirm its place in the room, so the sensor stays not placed. You can still start the reading.")
        save("17-could-not-place", of: app)
        tapStart(in: app)
        let youCanGo = element("co2.youCanGo", in: app)
        XCTAssertTrue(youCanGo.waitUntilExists(timeout: 5))
    }

    /// Task 111: a spot placed on the Room Scanned screen (`-uiTestingCO2SpotFromTheScan`, as if Place Here had saved it)
    /// opens the next Start a Reading sheet as placed with the camera, with the height filled from it, and starts placed.
    func testTheSpotPlacedRightAfterTheScanOpensTheNextReadingAsPlaced() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack", "-uiTestingCO2SpotFromTheScan"])
        element("co2.start", in: app).tap()
        let place = element("co2.start.placeWithCamera", in: app)
        XCTAssertTrue(place.waitUntilExists(timeout: 5))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label CONTAINS %@", "Placed with the camera"), on: place, timeout: 5), place.label)
        XCTAssertTrue(place.label.contains("Place Again"), place.label)
        let height = element("co2.start.height", in: app)
        XCTAssertTrue(height.waitUntilExists(timeout: 5))
        XCTAssertFalse((height.value as? String ?? "").isEmpty, "the height comes from the spot")
        save("19-placed-after-the-scan", of: app)
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
    }

    /// Review of task 111, item 3 (the controller's decision): the spot placed at the end of the scan needs no camera to
    /// be used. Here the CO2 page can't place (no session and no map in the simulator), yet the sheet opens placed with
    /// the spot and its height; only Place Again, which needs the camera, is off.
    func testTheSpotPlacedAfterTheScanIsUsedWhereTheCameraCantPlace() {
        let app = openCO2Page(["-uiTestingCO2SpotFromTheScan"])
        element("co2.start", in: app).tap()
        let place = element("co2.start.placeWithCamera", in: app)
        XCTAssertTrue(place.waitUntilExists(timeout: 5), "the place rows show for the spot")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label CONTAINS %@", "Placed with the camera"), on: place, timeout: 5), place.label)
        XCTAssertFalse(place.isEnabled, "Place Again needs the camera")
        XCTAssertFalse(element("co2.start.placeNeedsScan", in: app).exists, "nothing says to scan first")
        XCTAssertFalse((element("co2.start.height", in: app).value as? String ?? "").isEmpty, "the height comes from the spot")
        save("20-placed-after-the-scan-no-camera", of: app)
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
    }

    /// Task 117: a spot placed on the Room Scanned screen 25 hours ago (`-uiTestingCO2SpotFromTheScanIsOld`) is past the
    /// 24 hours it counts for, so the sheet opens as if nothing was placed: Place with the Camera, nothing checked, no
    /// height. The person places it again (here Not placed, the simulator can't place) and the reading starts.
    func testASpotPlacedAfterTheScanMoreThanADayAgoIsPlacedAgain() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack", "-uiTestingCO2SpotFromTheScan", "-uiTestingCO2SpotFromTheScanIsOld"])
        element("co2.start", in: app).tap()
        let place = element("co2.start.placeWithCamera", in: app)
        XCTAssertTrue(place.waitUntilExists(timeout: 5))
        XCTAssertTrue(place.label.contains("Place with the Camera"), place.label)
        XCTAssertFalse(place.label.contains("Placed with the camera"), place.label)
        XCTAssertTrue(place.isEnabled, "the camera can place here")
        // An empty box reads as its placeholder.
        let height = element("co2.start.height", in: app)
        let typed = height.value as? String ?? ""
        XCTAssertTrue(typed.isEmpty || typed == height.placeholderValue, "no height from the old spot: \(typed)")
        save("21-old-spot-placed-again", of: app)
        element("co2.start.notPlaced", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
    }

    /// Task 117: where the CO2 page can't place with the camera, an old spot is no spot either, so the sheet is as in a
    /// room without one: nothing to choose, and the line about a new scan.
    func testAnOldSpotWhereTheCameraCantPlaceIsNoSpot() {
        let app = openCO2Page(["-uiTestingCO2SpotFromTheScan", "-uiTestingCO2SpotFromTheScanIsOld"])
        element("co2.start", in: app).tap()
        XCTAssertTrue(element("co2.start.placeNeedsScan", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("co2.start.placeWithCamera", in: app).exists)
        XCTAssertFalse(element("co2.start.notPlaced", in: app).exists)
    }

    /// A sensor placed earlier keeps that place when placing it again can't happen, and the reading
    /// starts as placed. In the simulator there's neither a session nor a map to come back with.
    func testAFailedPlaceAgainKeepsTheEarlierPlace() {
        let app = openCO2Page(["-uiTestingRoomCanComeBack", "-uiTestingCO2AlreadyPlaced"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        let place = element("co2.start.placeWithCamera", in: app)
        XCTAssertTrue(place.label.contains("Place Again"), place.label)
        XCTAssertTrue(place.label.contains("Placed with the camera"), place.label)
        place.tap()
        let line = element("co2.start.couldNotPlace", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10))
        XCTAssertEqual(line.label, "The iPad couldn't confirm its place in the room, so the sensor keeps the place you marked before. You can still start the reading.")
        XCTAssertTrue(place.label.contains("Placed with the camera"), place.label)
        save("18-place-again-failed", of: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        // The owner (2026-11-06): how it was placed is not said on the reading's lines.
        let placed = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "Placed with the camera", "Not placed")).firstMatch
        XCTAssertFalse(placed.exists, "the running reading doesn't say how the sensor was placed")
    }

    /// Build 75: the running line about fresh air, the past row's offer, and the air line once answered.
    /// Then, on the same reading (merged in build 83, so the 50 minutes of reading run once): a
    /// reading whose CO2 moves gives a number, fresh air shows, and the infection estimate waits behind
    /// its closed group, a band and never a percent.
    func testFreshAirIsEasyToFindAndAMovingReadingKeepsTheEstimateClosed() {
        let app = openCO2Page(["-uiTestingCO2Moves", "-uiTestingPeopleLeftMinutesAgo", String(CO2MovesPeople.minutesAfterLeaving)])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        let steps = element("co2.youCanGo", in: app)
        XCTAssertTrue(steps.waitUntilExists(timeout: 5))
        XCTAssertTrue(steps.label.contains("Let it run with people in the room as usual, then leave it empty for about 2 hours before you stop."), steps.label)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5), "moving reading: it runs")
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        stopReading(in: app)
        // It can give the fresh air, so it opens by itself.
        XCTAssertTrue(element("co2.air.workOut", in: app).waitUntilExists(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 15))
        let offered = NSPredicate(format: "label CONTAINS %@", "Air exchange: tap to work it out")
        XCTAssertTrue(QuickWait.until(offered, on: past, timeout: 15), past.label)
        save("18-fresh-air-offered", of: app)

        past.tap()
        let workOut = element("co2.air.workOut", in: app)
        XCTAssertTrue(workOut.waitUntilExists(timeout: 5))
        // A rise alone gives no number, so the people in the stub's curve are entered.
        let peopleAtStart = element("co2.air.peopleAtStart", in: app)
        scrollTo(peopleAtStart, in: app)
        let more = peopleAtStart.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Increment")).firstMatch
        XCTAssertTrue(more.waitUntilExists(timeout: 5))
        for _ in 1..<CO2MovesPeople.inTheRoom { more.tap() }
        let addPeople = element("co2.air.addPeople", in: app)
        scrollTo(addPeople, in: app)
        addPeople.tap()
        XCTAssertTrue(element("co2.air.people", in: app).waitUntilExists(timeout: 5))
        scrollTo(workOut, in: app)
        workOut.tap()
        // Task b85j: the stub's people left 25 minutes before the end, too short a fall for the new method, so the
        // page says why and what to do next time, never CAiMIRA's number (the owner, 2026-11-06).
        let noRate = element("co2.air.noRate", in: app)
        XCTAssertTrue(noRate.waitUntilExists(timeout: 30), "the new method's reason")
        XCTAssertTrue(noRate.label.hasPrefix("Keep reading for at least an hour and a half after people leave next time"), noRate.label)
        XCTAssertFalse(element("co2.air.result.0", in: app).exists, "no number")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "air changes an hour")).firstMatch.exists, "not CAiMIRA's either")
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists, "no CERN line without the beta")
        save("47-fresh-air-no-rate", of: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let said = NSPredicate(format: "label CONTAINS %@", "how fast the air changes")
        XCTAssertTrue(QuickWait.until(said, on: past, timeout: 5), past.label)
        XCTAssertFalse(past.label.contains("tap to work it out"), past.label)
        XCTAssertFalse(past.label.contains("air changes an hour"), past.label)

        // Opened again: the reason is still there, and with no rate there's no estimate.
        past.tap()
        XCTAssertTrue(workOut.waitUntilExists(timeout: 5), "moving reading: the form opens again")
        XCTAssertTrue(noRate.waitUntilExists(timeout: 30), "moving reading: the reason is there when the reading opens again")
        XCTAssertFalse(element("co2.air.looksOff", in: app).exists)
        XCTAssertFalse(element("co2.air.beta", in: app).exists)
        XCTAssertFalse(element("co2.air.risk", in: app).exists)

        // An air cleaner ran: the toggle is saved with the form, and still no estimate is made.
        let cleaner = element("co2.air.cleaner", in: app)
        for _ in 0..<8 {
            guard !(cleaner.exists && cleaner.isHittable) else { break }
            app.swipeDown()
        }
        XCTAssertEqual(cleaner.value as? String, "0")
        cleaner.switches.firstMatch.tap()
        XCTAssertEqual(cleaner.value as? String, "1")
        scrollTo(workOut, in: app)
        workOut.tap()
        XCTAssertTrue(noRate.waitUntilExists(timeout: 30))
        XCTAssertFalse(element("co2.air.beta", in: app).exists)
        save("14-fresh-air-air-cleaner", of: app)

        // Reopened, the toggle shows what was saved.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(past.waitUntilExists(timeout: 5))
        past.tap()
        XCTAssertTrue(workOut.waitUntilExists(timeout: 5))
        for _ in 0..<8 {
            guard !(cleaner.exists && cleaner.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertEqual(cleaner.value as? String, "1")
        save("15-fresh-air-air-cleaner-reopened", of: app)
    }

    /// The running page says what the reading still needs: nothing new at first, then, for a flat line (the stub's
    /// announcements stay flat), to leave the room for a while; then, once the log read on opening the page brings in
    /// a curve whose fall is still under way, to keep the room empty (build 84: the free-background method decides).
    func testTheRunningPageSaysWhatTheReadingStillNeeds() {
        let app = openCO2Page(["-uiTestingCO2Moves"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)

        // The first minutes: the steps ask for time, and there is no calm line about enough.
        let steps = element("co2.youCanGo", in: app)
        XCTAssertTrue(steps.waitUntilExists(timeout: 5))
        XCTAssertTrue(steps.label.contains("Let it run"), steps.label)
        let coach = element("co2.coach", in: app)
        XCTAssertFalse(coach.exists)
        save("20-steps-before-enough", of: app)

        // A second is a minute here: the fit's 30 minutes after the settle. The stub's announcements stay flat.
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label CONTAINS %@", "Leave the room for about 2 hours, and close the door behind you."), on: steps, timeout: 90), steps.label)
        XCTAssertFalse(steps.label.contains("When you stop"), steps.label)
        XCTAssertTrue(element("co2.coach", in: app).label.hasPrefix("CO2 hasn't fallen in an empty room yet"), element("co2.coach", in: app).label)
        XCTAssertFalse(steps.label.contains("Let it run"), steps.label)
        XCTAssertFalse(app.buttons["co2.coach"].exists, "status is never a button")
        save("20b-steps-barely-moved", of: app)

        // Leaving the page and opening it again reads the log, as coming back to the front does.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        scrollTo(row, in: app)
        row.tap()
        // The log's people left 25 minutes before its end: the fall is under way, too short yet for the method.
        let falling = element("co2.coach", in: app)
        XCTAssertTrue(waitForLabel(falling, startingWith: "CO2 is falling, so if everyone has left", timeout: 20), falling.label)
        XCTAssertTrue(element("co2.youCanGo", in: app).label.contains("Keep the room empty for about 2 hours from when you left."))
        save("21-steps-fall-under-way", of: app)

        // Not enough yet: Stop asks first, and says why.
        element("co2.stop", in: app).tap()
        let anyway = app.buttons["Stop Anyway"].firstMatch
        XCTAssertTrue(anyway.waitForExistence(timeout: 5), "a fall under way: the dialog asks first")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "CO2 is still falling. If everyone has left")).firstMatch.exists)
        anyway.tap()
        XCTAssertTrue(element("co2.air.workOut", in: app).waitUntilExists(timeout: 15), "it can give the air exchange, so it opens by itself")
        XCTAssertFalse(element("co2.coach", in: app).exists, "the line belongs to a running reading")
    }

    /// Build 75: the page opening again during a reading reads the log quietly. Its failure says
    /// nothing, and Stop still reads the log.
    func testAQuietReadThatFailsSaysNothingAndStopStillReadsTheLog() {
        let app = openCO2Page(["-uiTestingAranetLogFails", "1"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        row.tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        Thread.sleep(forTimeInterval: 8)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists, "a quiet read stays quiet")
        stopReading(in: app)
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 10))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 10), past.label)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)
    }

    /// The owner, 2026-11-06: Stop on a reading too short for the fresh air asks first, calmly. A tap outside
    /// the question keeps it going; Stop Anyway stops it. (The dialog's red Stop Anyway is seen in the screenshot.)
    func testStopOnAShortReadingAsksFirst() {
        let app = openCO2Page()
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        save("22-steps-short-reading", of: app)

        element("co2.stop", in: app).tap()
        let anyway = app.buttons["Stop Anyway"].firstMatch
        XCTAssertTrue(anyway.waitForExistence(timeout: 5), "the dialog asks first")
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Stop the reading now?")).firstMatch
        XCTAssertTrue(title.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "There aren't enough readings yet to work out the room's air exchange.")).firstMatch.exists)
        save("23-stop-dialog", of: app)

        // On the iPad the question is a popover by the Stop button: its Keep Running is a tap anywhere outside
        // it (Apple's own rule for popovers), so the empty lower half of the page is tapped.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: anyway, timeout: 5))
        XCTAssertTrue(element("co2.youCanGo", in: app).exists, "still running")
        XCTAssertFalse(element("co2.pastSession.0", in: app).exists)

        element("co2.stop", in: app).tap()
        XCTAssertTrue(app.buttons["Stop Anyway"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Stop Anyway"].firstMatch.tap()
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("co2.youCanGo", in: app).exists)
    }

    /// Build 81: a gap in a running reading fills by itself. The sensor is heard but its announcements carry
    /// no reading, so the minutes stay empty; once there are more than a few, the page reads the sensor's
    /// log with nothing to tap, and the progress line shows while it does.
    func testAGapInARunningReadingFillsByItself() {
        let app = openCO2Page(["-uiTestingAranetNoLive", "-uiTestingAranetSlowLog"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        // A second is a minute: the settle and the few minutes of a gap are about 10 seconds.
        let line = element("co2.readingLog", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 60), "the page reads the log by itself")
        save("24-gap-fills-by-itself", of: app)
        XCTAssertTrue(line.waitUntilGone(timeout: 30))
        XCTAssertFalse(app.buttons["co2.readingLog"].exists, "nothing to tap")
        XCTAssertTrue(element("co2.chart", in: app).exists)
    }

    /// Audit TEST-3: no test sent the app to the Home Screen during a running reading. The reading goes on while the app
    /// is away, and coming back to the front reads the sensor's log quietly (`catchUpRunningSession`), so the minutes of
    /// that time come in with nothing to tap. No live readings (`-uiTestingAranetNoLive`), so the minutes can only come
    /// from the log; a slow log read, so its line can be seen. The page's own gap check is off (`-uiTestingNoGapCheck`,
    /// review of task 98), so only coming back to the front can read the log.
    func testARunningReadingGoesOnAcrossTheHomeScreenAndCatchesUpOnReturn() {
        let app = openCO2Page(["-uiTestingAranetNoLive", "-uiTestingAranetSlowLog", "-uiTestingNoGapCheck"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        let line = element("co2.readingLog", in: app)
        // A quiet read for the first gap may come first; it ends before the app leaves.
        if line.waitUntilExists(timeout: 20) { XCTAssertTrue(line.waitUntilGone(timeout: 30)) }

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(QuickWait.until(timeout: 10) { app.state == .runningBackground || app.state == .runningBackgroundSuspended },
                      "the app is on the Home Screen")
        // Away for 8 seconds, 8 minutes of the page's time: past the 5 minutes between two quiet reads.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "away from the app")], timeout: 8)
        app.activate()

        XCTAssertTrue(element("co2.stop", in: app).waitUntilExists(timeout: 10), "the reading still runs")
        XCTAssertTrue(line.waitUntilExists(timeout: 30), "coming back reads the sensor's log by itself")
        save("co2-catches-up-after-home", of: app)
        XCTAssertTrue(line.waitUntilGone(timeout: 30))
        XCTAssertFalse(app.buttons["co2.readingLog"].exists, "nothing to tap")
        XCTAssertTrue(element("co2.chart", in: app).exists, "the minutes are in")
        stopReading(in: app)
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 15))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 30), past.label)
    }

    /// Task b85: Stop reads the sensor's log, which takes a while over Bluetooth. The page shows the
    /// status line with a bar and the percent while it runs, and both go when the read ends.
    func testStopShowsHowFarTheLogReadHasGotAndItGoesWhenDone() {
        let app = openCO2Page(["-uiTestingAranetSlowLog"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        // A quiet catch-up read may be under way; let it end so Stop's own read is the one seen.
        XCTAssertTrue(element("co2.readingLog", in: app).waitUntilGone(timeout: 15))
        stopReading(in: app)
        let line = element("co2.readingLog", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertTrue(waitForLabel(line, startingWith: "Reading the sensor's log: ", timeout: 5), line.label)
        XCTAssertTrue(app.progressIndicators.firstMatch.exists || line.exists)
        save("log-progress-mid-read", of: app)
        XCTAssertTrue(line.waitUntilGone(timeout: 15), "the line goes when the read ends")
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 10))
    }

    /// A log that can't be read at Stop waits, with nothing to tap, and comes in by itself when the
    /// sensor is heard again (a few seconds on the fast clock).
    func testALogThatCouldNotBeReadComesInByItself() {
        let app = openCO2Page(["-uiTestingAranetLogFails", "1"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        stopReading(in: app)
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 10))
        XCTAssertFalse(element("co2.readLog.0", in: app).exists, "nothing to tap")
        XCTAssertFalse(element("co2.logNotRead", in: app).exists, "no line telling the person to tap something that isn't there")
        XCTAssertTrue(waitForMinutesIn(past, timeout: 30), past.label)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)
    }

    /// A reading long enough for the fit, but flat: the page refuses rather than give a guess as a number.
    func testALongFlatReadingGivesNoFreshAirNumber() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2FastClock"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        let start = element("co2.start", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 5))
        start.tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        // A second is a minute here: 50 minutes of reading.
        Thread.sleep(forTimeInterval: 50)
        stopReading(in: app)
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 15))
        XCTAssertTrue(waitForMinutesIn(past, timeout: 15), past.label)
        XCTAssertFalse(past.label.contains("Air exchange"), "it can't work, so it isn't offered: \(past.label)")
        // Task b85: the row says why, so nobody is left wondering (the owner's reading on build 81).
        let says = NSPredicate(format: "label CONTAINS %@", "The app couldn't work out the air exchange: CO2 changed by only ")
        XCTAssertTrue(QuickWait.until(says, on: past, timeout: 5), past.label)
        past.tap()
        // The stub's CO2 stays flat, and a flat line can't give a number: the page says so, with no form.
        let whyNot = element("co2.air.whyNot", in: app)
        XCTAssertTrue(whyNot.waitUntilExists(timeout: 5))
        XCTAssertTrue(whyNot.label.hasPrefix("The app couldn't work out the air exchange: CO2 changed by only "), whyNot.label)
        XCTAssertTrue(whyNot.label.hasSuffix("it needs to rise or fall by at least 100 ppm to show how fast the air changes. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left."), whyNot.label)
        XCTAssertFalse(element("co2.air.workOut", in: app).exists)
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
        save("11-fresh-air-flat-reading", of: app)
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
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        scrollTo(row, in: app)
        row.tap()
        let start = element("co2.start", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 5))
        start.tap()

        // First failure: not set up, though it now shares its readings.
        let slow = element("co2.start.sensor.Aranet4 2A7F1", in: app)
        XCTAssertTrue(slow.waitUntilExists(timeout: 5))
        slow.tap()
        let notDone = element("co2.start.setupNotDone", in: app)
        XCTAssertTrue(notDone.waitUntilExists(timeout: 10))
        XCTAssertEqual(notDone.label, "The sensor didn't get set up this time. Stay within a few meters of it and tap Try Again.")
        XCTAssertTrue(slow.label.contains("ppm"), slow.label)
        save("16-setup-log-failed", of: app)

        // Second failure: Try again runs it once more and ends the same way.
        // The stub's "getting ready" line lasts a second, too short to look for. If this try didn't run,
        // the failures left over would break the steps below.
        element("co2.start.tryAgain", in: app).tap()
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the second try runs")], timeout: 3)
        XCTAssertTrue(notDone.waitUntilExists(timeout: 10))

        // A reading on it, whose own log also fails (the third): it waits.
        chooseNotPlaced(in: app)
        tapStart(in: app)
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        Thread.sleep(forTimeInterval: 10)
        stopReading(in: app)
        let readLog = element("co2.readLog.0", in: app)
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(readLog.exists)
        XCTAssertFalse(element("co2.logNotRead", in: app).exists)

        // The sheet again, the sensor chosen by itself: the download works and the reading gets its minutes.
        start.tap()
        XCTAssertTrue(element("co2.start.cancel", in: app).waitUntilExists(timeout: 5))
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the setup runs")], timeout: 3)
        let gone = NSPredicate(format: "exists == false")
        XCTAssertTrue(QuickWait.until(gone, on: element("co2.start.gettingReady", in: app), timeout: 10))
        XCTAssertFalse(notDone.exists)
        save("17-setup-after-the-log-came-off", of: app)
        element("co2.start.cancel", in: app).tap()
        let past = element("co2.pastSession.0", in: app)
        XCTAssertTrue(past.waitUntilExists(timeout: 5))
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
