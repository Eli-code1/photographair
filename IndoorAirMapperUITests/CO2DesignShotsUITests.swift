import XCTest

/// The pictures of the CO2 screens for the design review: every state, portrait and landscape, on
/// made-up readings (`-uiTestingCO2Seed`). Pictures go to SENSOR_SCREENSHOT_DIR. Each state also checks
/// what it's meant to show, so this is a test too and not only a camera.
@MainActor
final class CO2DesignShotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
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
        if let directory = ProcessInfo.processInfo.environment["SENSOR_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func settle() {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the layout settles")], timeout: 1.2)
    }

    /// True when the pictures are wanted (the design review sets SENSOR_SCREENSHOT_DIR).
    private var picturesWanted: Bool { ProcessInfo.processInfo.environment["SENSOR_SCREENSHOT_DIR"] != nil }

    /// The screen as it is, standing and on its side. Nothing is checked on its side, so a run
    /// without SENSOR_SCREENSHOT_DIR (the full suite) takes the standing picture at once and skips
    /// the turn and the pauses that only make the pictures sharp.
    private func both(_ name: String) {
        guard picturesWanted else {
            save("\(name)-portrait")
            return
        }
        settle()
        save("\(name)-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        settle()
        save("\(name)-landscape")
        XCUIDevice.shared.orientation = .portrait
        settle()
    }

    private func launch(_ extra: [String], room: String = "HVAC Candidate Test Room") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingAranetStub"] + extra
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 20))
        card.tap()
        let roomRow = element("project.viewRoom.\(room)", in: app)
        XCTAssertTrue(roomRow.waitUntilExists(timeout: 10))
        roomRow.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        for _ in 0..<8 {
            guard !(row.exists && row.isHittable) else { break }
            app.swipeUp()
        }
        row.tap()
        return app
    }

    private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        settle()
    }

    private func open(_ index: Int, in app: XCUIApplication) {
        let row = element("co2.pastSession.\(index)", in: app)
        for _ in 0..<6 {
            guard !(row.exists && row.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "row \(index)")
        row.tap()
        settle()
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            guard !(element.exists && element.isHittable) else { break }
            app.swipeUp()
        }
    }

    func test1EmptyPageAndStartSheets() {
        let app = launch([])
        XCTAssertTrue(element("co2.pageLine", in: app).waitUntilExists(timeout: 5))
        both("01-empty-page")
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 5))
        sensor.tap()
        both("02-start-sheet-map-missing")
        app.terminate()

        let noScan = launch(["-uiTestingCO2NoRoomSize"])
        element("co2.start", in: noScan).tap()
        let reason = element("co2.start.placeNeedsScan", in: noScan)
        XCTAssertTrue(reason.waitUntilExists(timeout: 5))
        XCTAssertEqual(reason.label, "Scan the room first to mark the sensor's place and get the air exchange.")
        both("03-start-sheet-no-scan")
        noScan.terminate()

        let scan = launch(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: scan).tap()
        XCTAssertTrue(element("co2.start.placeFooter", in: scan).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("co2.start.sensor.Aranet4 2A7F1", in: scan).waitUntilExists(timeout: 5))
        element("co2.start.sensor.Aranet4 12345", in: scan).tap()
        both("04-start-sheet-with-scan")
        element("co2.start.placeWithCamera", in: scan).tap()
        XCTAssertTrue(element("co2.start.couldNotPlace", in: scan).waitUntilExists(timeout: 15))
        both("05-start-sheet-could-not-place")
    }

    func test2SetupFailed() {
        let app = launch(["-uiTestingCO2FastClock", "-uiTestingAranetLogFails", "3"])
        element("co2.start", in: app).tap()
        let slow = element("co2.start.sensor.Aranet4 2A7F1", in: app)
        XCTAssertTrue(slow.waitUntilExists(timeout: 5))
        slow.tap()
        XCTAssertTrue(element("co2.start.setupNotDone", in: app).waitUntilExists(timeout: 10))
        XCTAssertTrue(element("co2.start.tryAgain", in: app).exists)
        both("06-start-sheet-setup-failed")
    }

    func test3ReadingElsewhere() {
        let app = launch(["-uiTestingRoomCanComeBack"])
        element("co2.start", in: app).tap()
        let sensor = element("co2.start.sensor.Aranet4 12345", in: app)
        XCTAssertTrue(sensor.waitUntilExists(timeout: 10))
        sensor.tap()
        element("co2.start.notPlaced", in: app).tap()
        element("co2.start.go", in: app).tap()
        XCTAssertTrue(element("co2.youCanGo", in: app).waitUntilExists(timeout: 5))
        back(app)
        back(app)
        let other = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(other.waitUntilExists(timeout: 5))
        other.tap()
        let row = element("room.co2", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        for _ in 0..<8 {
            guard !(row.exists && row.isHittable) else { break }
            app.swipeUp()
        }
        row.tap()
        element("co2.start", in: app).tap()
        XCTAssertTrue(sensor.waitUntilExists(timeout: 10))
        sensor.tap()
        XCTAssertTrue(element("co2.start.readingElsewhere", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("co2.start.chooseWhereFirst", in: app).exists)
        both("07-start-sheet-reading-elsewhere")
    }

    func test4Running() {
        var app = launch(["-uiTestingCO2Seed", "started"])
        let line = element("co2.youCanGo", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertTrue(line.label.hasPrefix("Next steps: Leave the sensor where it is."), line.label)
        XCTAssertEqual(element("co2.stop", in: app).label, "Stop")
        XCTAssertFalse(element("co2.away", in: app).exists)
        both("08-running-just-started")
        app.terminate()

        app = launch(["-uiTestingCO2Seed", "ten"])
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        let later = element("co2.youCanGo", in: app)
        XCTAssertTrue(later.waitUntilExists(timeout: 5))
        let runningFor = element("co2.runningFor", in: app)
        XCTAssertTrue(runningFor.label == "Running for 12 min" || runningFor.label == "Running for 13 min", runningFor.label)
        XCTAssertTrue(later.label.hasPrefix("Next steps: Leave the sensor"), later.label)
        both("09-running-after-ten-minutes")
        app.terminate()

        app = launch(["-uiTestingCO2Seed", "away", "-uiTestingAranetSilent"])
        let away = element("co2.away", in: app)
        XCTAssertTrue(away.waitUntilExists(timeout: 5))
        XCTAssertEqual(away.label, "The sensor keeps reading while you're away: the chart fills in when you're back near it.")
        XCTAssertFalse(app.staticTexts["Missing"].exists, "no Missing on a running chart")
        both("10-running-app-away-with-a-gap")
    }

    /// Every past reading of the "past" seed, one after the other. Until build 83 the dark pictures
    /// (27, 28: run with the simulator set to dark) and the day long reading's form (29) were two
    /// more tests on the same seed; they are steps here now.
    func test5PastReadings() {
        let app = launch(["-uiTestingCO2Seed", "past"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("co2.pageLine", in: app).exists, "only before the first reading")
        save("27-dark-past-list")
        both("11-past-list")
        // Task b86 (the re-review's M5): the row of a reading worked out before the new method says to open it.
        let old = element("co2.pastSession.1", in: app)
        XCTAssertTrue(old.label.contains("Open this reading and tap Work Out the Air Exchange."), old.label)

        // Long enough, nothing worked out, a window change from the room's log already in the form.
        open(0, in: app)
        XCTAssertTrue(element("co2.air.workOut", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("co2.air.airRow", in: app).waitUntilExists(timeout: 5), "prefilled from the room's log")
        XCTAssertTrue(element("co2.air.fromLog", in: app).exists, "and it says so")
        XCTAssertTrue(element("co2.chart", in: app).exists)
        both("12-past-no-answer-window-prefilled-top")
        scrollTo(element("co2.air.workOut", in: app), in: app)
        both("13-past-no-answer-form")

        // A refusal stays with its own reading.
        let start = element("co2.air.peopleAtStart", in: app)
        for _ in 0..<8 {
            guard !(start.exists && start.isHittable) else { break }
            app.swipeDown()
        }
        start.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Decrement")).firstMatch.tap()
        scrollTo(element("co2.air.workOut", in: app), in: app)
        element("co2.air.workOut", in: app).tap()
        // Task b85j: nobody in the room and no fall to read, so the new method's reason, not CAiMIRA's refusal.
        let note = element("co2.air.noRate", in: app)
        XCTAssertTrue(note.waitUntilExists(timeout: 30))
        // Build 84: the line says what to do next time. Build 97 (audit SENS-2, Eli's "Ask about people"): with nobody
        // named, the rise in this reading is far faster than no one could make it, so the page asks about people instead;
        // a count there lets the rise give an answer.
        XCTAssertTrue(note.label.contains("close the door and leave the room for about 2 hours")
                      || note.label.contains("Were more people in the room?"), note.label)
        both("14-past-refused-by-the-fit")
        back(app)
        // The reason is still there after reopening.
        open(0, in: app)
        XCTAssertTrue(element("co2.air.noRate", in: app).waitUntilExists(timeout: 5), "a refusal's reason is saved")
        back(app)
        open(1, in: app)
        XCTAssertFalse(element("co2.air.noRate", in: app).exists, "one reading's refusal isn't the next one's")
        // Fix round 2: a CAiMIRA answer from before the new method, here one that didn't fit: no doubt line, only
        // the line to work it out again.
        let again = element("co2.air.workOutAgain", in: app)
        XCTAssertTrue(again.waitUntilExists(timeout: 5))
        XCTAssertEqual(again.label, "Tap Work Out the Air Exchange to see this reading's answer.")
        XCTAssertFalse(element("co2.air.looksOff", in: app).exists)
        both("45-past-worked-out-before-asks-again")
        back(app)

        open(2, in: app)
        let flat = element("co2.air.whyNot", in: app)
        XCTAssertTrue(flat.waitUntilExists(timeout: 5))
        XCTAssertTrue(flat.label.hasPrefix("The app couldn't work out the air exchange: CO2 changed by only "), flat.label)
        XCTAssertTrue(flat.label.hasSuffix("it needs to rise or fall by at least 100 ppm to show how fast the air changes. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left."), flat.label)
        XCTAssertFalse(element("co2.air.workOut", in: app).exists)
        both("16-past-refused-barely-moved")
        back(app)

        open(3, in: app)
        XCTAssertTrue(flat.waitUntilExists(timeout: 5))
        XCTAssertEqual(flat.label, "Read for at least 40 minutes to get the air exchange: this one ran 18.")
        XCTAssertTrue(element("co2.detail.notes", in: app).exists)
        both("17-past-refused-too-short")
        back(app)

        // More than one stretch, an air cleaner, marks, minutes left out: worked out by CAiMIRA before the new
        // method, so it asks to be worked out again (fix round 2) and shows none of CAiMIRA's numbers.
        open(4, in: app)
        XCTAssertTrue(element("co2.chart", in: app).waitUntilExists(timeout: 5), "dark check: reading 4 has its chart")
        save("28-dark-past-reading")
        XCTAssertTrue(element("co2.air.workOutAgain", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "air changes an hour")).firstMatch.exists)
        XCTAssertTrue(element("co2.detail.quality", in: app).label.contains("someone breathed on the sensor"), element("co2.detail.quality", in: app).label)
        both("18-past-more-than-one-stretch-marks-top")
        app.swipeUp()
        both("19-past-more-than-one-stretch-form")
        back(app)

        // One CAiMIRA answer from before, with its estimate: no number and no estimate now. Work Out gives the new
        // method's answer (here its reason: the fall is too short), and changing the form makes it stale.
        open(5, in: app)
        XCTAssertTrue(element("co2.air.workOutAgain", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
        XCTAssertFalse(element("co2.air.beta", in: app).exists, "no estimate from CAiMIRA's rate")
        both("46-past-caimira-answer-asks-again")
        scrollTo(element("co2.air.workOut", in: app), in: app)
        element("co2.air.workOut", in: app).tap()
        let worked = element("co2.air.noRate", in: app)
        for _ in 0..<8 { app.swipeDown() }
        XCTAssertTrue(worked.waitUntilExists(timeout: 30))
        XCTAssertFalse(element("co2.air.workOutAgain", in: app).exists)
        both("20-past-with-an-answer")
        let people = element("co2.air.peopleAtStart", in: app)
        for _ in 0..<8 {
            guard !(people.exists && people.isHittable) else { break }
            app.swipeDown()
        }
        people.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Increment")).firstMatch.tap()
        for _ in 0..<8 { app.swipeDown() }
        let stale = element("co2.air.stale", in: app)
        XCTAssertTrue(stale.waitUntilExists(timeout: 5))
        XCTAssertEqual(stale.label, "You've changed the people, times, or air cleaner since this was worked out, so tap Work Out the Air Exchange to update it.")
        both("23-past-stale-answer")
        back(app)

        // Three days.
        open(6, in: app)
        XCTAssertTrue(element("co2.chart", in: app).waitUntilExists(timeout: 5))
        both("24-past-three-days")

        // A reading that crosses midnight shows dates in its rows; made up by the three day seed.
        let add = element("co2.air.addPeople", in: app)
        scrollTo(add, in: app)
        if add.exists {
            add.tap()
            settle()
            save("29-past-row-with-date-portrait")
        }
    }

    /// Task b85j: the new fresh air answer, worked out by the method from the seeded readings. 0: a room that airs
    /// out to outdoor air after a crowd leaves (the estimate from the new rate); 1: a closed house, house air,
    /// someone breathing on the sensor left out (no estimate); 2: a fall too short to read, where CAiMIRA's
    /// number (saved for the export) must not show.
    func test5BNewFreshAirAnswers() {
        let app = launch(["-uiTestingCO2Seed", "exchange"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 10))
        both("40-new-answers-list")

        open(0, in: app)
        let outdoor = element("co2.air.result.0", in: app)
        XCTAssertTrue(outdoor.waitUntilExists(timeout: 5))
        // Task b97: the firm answer is a white label and value row, its unit in the value, under Firm Answer.
        XCTAssertTrue(outdoor.label.contains(" per hour"), outdoor.label)
        XCTAssertFalse(outdoor.label.contains("About"), outdoor.label)
        XCTAssertFalse(outdoor.label.contains("rest of the building"), outdoor.label)
        XCTAssertEqual(element("co2.air.answerHeader", in: app).label.lowercased(), "estimated dilution")
        XCTAssertTrue(element("co2.air.firm.footer", in: app).label.hasPrefix("From CO2 falling in the empty room. At this rate, CO2 above background would halve in"),
                      element("co2.air.firm.footer", in: app).label)
        XCTAssertFalse(element("co2.air.rough.use", in: app).exists, "no offer beside a firm answer")
        // An estimated background does not identify the source.
        XCTAssertTrue(element("co2.air.incoming", in: app).label.contains("ppm CO2"), element("co2.air.incoming", in: app).label)
        XCTAssertFalse(element("co2.air.incoming", in: app).label.contains("outdoor air"))
        XCTAssertTrue(element("co2.air.firm.footer", in: app).label.contains("The outdoor share is unknown."))
        both("41-new-answer-outdoor-air")
        let beta = element("co2.air.beta", in: app)
        scrollTo(beta, in: app)
        XCTAssertTrue(beta.exists, "outdoor-like air: the estimate from the new rate")
        XCTAssertTrue(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists, "the CERN line with the beta")
        // Fix round 2 (the re-review's N3): the picture with the beta open, so the risk from the new rate shows.
        // Build 105 (the owner's choice Y): the band is a value row, its caveats right under it, the background one
        // tap away on its own page.
        app.swipeUp()
        let risk = element("co2.air.risk", in: app)
        XCTAssertTrue(risk.waitUntilExists(timeout: 5))
        XCTAssertTrue(risk.label.contains("One other person catching it"), risk.label)
        XCTAssertTrue(risk.label.contains(" in 100"), risk.label)
        XCTAssertTrue(element("co2.air.estimateFooter", in: app).label.contains("This isn't medical advice."))
        both("42-new-answer-outdoor-air-estimate-open")
        let about = element("co2.air.aboutEstimate", in: app)
        XCTAssertTrue(about.waitUntilExists(timeout: 5))
        about.tap()
        // Task b86: the line about this app says what is true now, on the page of its own.
        let ours = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "The reading can't confirm that assumption.")).firstMatch
        XCTAssertTrue(ours.waitUntilExists(timeout: 5), "the background page")
        XCTAssertTrue(app.staticTexts["What CERN says"].exists)
        both("50-about-this-estimate")
        let license = element("estimate.license", in: app)
        for _ in 0..<4 {
            guard !(license.exists && license.isHittable) else { break }
            app.swipeUp()
        }
        license.tap()
        XCTAssertTrue(app.navigationBars["CAiMIRA License"].waitForExistence(timeout: 5), "the license one tap further")
        both("51-caimira-license")
        back(app)
        back(app)
        back(app)

        open(1, in: app)
        let house = element("co2.air.result.0", in: app)
        XCTAssertTrue(house.waitUntilExists(timeout: 5))
        XCTAssertFalse(house.label.contains("rest of the building"), "the next row says it: \(house.label)")
        XCTAssertTrue(element("co2.air.incoming", in: app).label.contains("ppm CO2"), element("co2.air.incoming", in: app).label)
        XCTAssertTrue(element("co2.air.firm.footer", in: app).label.hasSuffix("A stretch when someone sat close to the sensor was left out."),
                      element("co2.air.firm.footer", in: app).label)
        XCTAssertFalse(element("co2.air.beta", in: app).exists, "house air: no estimate")
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists)
        both("43-new-answer-house-air")
        back(app)

        open(2, in: app)
        let noRate = element("co2.air.noRate", in: app)
        XCTAssertTrue(noRate.waitUntilExists(timeout: 5))
        XCTAssertEqual(noRate.label, "CO2 fell by less than 100 ppm. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left.")
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "air changes an hour")).firstMatch.exists, "CAiMIRA's 0.1 stays in the file")
        both("44-new-method-no-rate")
    }

    /// Task b97: the rough answer from CO2 rising after people came in, on a stopped reading's page: offered, used,
    /// and left out again. The seed's numbers are made up and saved as Work Out saves them.
    func test5CRoughAnswer() {
        let app = launch(["-uiTestingCO2Seed", "rough"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 10))
        open(0, in: app)
        let offer = element("co2.air.rough.offer", in: app)
        XCTAssertTrue(offer.waitUntilExists(timeout: 5))
        XCTAssertTrue(offer.label.contains("About 0.8 per hour"), offer.label)
        XCTAssertEqual(element("co2.air.answerHeader", in: app).label.lowercased(), "rough answer")
        XCTAssertEqual(element("co2.air.rough.footer", in: app).label,
                       "From CO2 rising after people came in, so it could be off by half. The outdoor share is unknown.")
        XCTAssertTrue(element("co2.air.noRate", in: app).exists, "the reason no fall gave a number comes first")
        XCTAssertFalse(element("co2.air.result.0", in: app).exists, "not the reading's answer until it's used")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Could be")).firstMatch.exists, "no range on the screen")
        both("51-rough-answer-offered")

        let use = element("co2.air.rough.use", in: app)
        scrollTo(use, in: app)
        use.tap()
        let used = element("co2.air.result.0", in: app)
        XCTAssertTrue(used.waitUntilExists(timeout: 5))
        XCTAssertTrue(used.label.contains("About 0.8 per hour"), used.label)
        XCTAssertEqual(element("co2.air.answerHeader", in: app).label.lowercased(), "rough answer", "the rough header stays")
        XCTAssertTrue(element("co2.air.rough.leaveOut", in: app).exists)
        XCTAssertFalse(element("co2.air.beta", in: app).exists, "no infection estimate from a rise")
        both("52-rough-answer-used")
        back(app)
        let row = element("co2.pastSession.0", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        XCTAssertTrue(row.label.contains("CO2 dilution · About"), row.label)
        both("53-rough-answer-used-list")

        open(0, in: app)
        let leave = element("co2.air.rough.leaveOut", in: app)
        scrollTo(leave, in: app)
        leave.tap()
        XCTAssertTrue(element("co2.air.rough.use", in: app).waitUntilExists(timeout: 5), "Leave It Out, with no dialog: the offer again")
        XCTAssertFalse(element("co2.air.result.0", in: app).exists)
    }

    func test6PastRoomWithNoScan() {
        let app = launch(["-uiTestingCO2Seed", "past", "-uiTestingCO2NoRoomSize"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 5))
        both("25-past-list-no-scan")
        open(0, in: app)
        let line = element("co2.air.whyNot", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "Scan the room first: the air exchange depends on its size.")
        both("26-past-refused-no-scan")
    }

    /// Run with the simulator set to dark (`simctl ui <id> appearance dark`): the page has no switch of its own.
    func test9LogStates() {
        let app = launch(["-uiTestingCO2Seed", "logs", "-uiTestingAranetSilent"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 5))
        both("30-log-states-list")
        open(0, in: app)
        XCTAssertTrue(element("co2.detail.agedOff", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("co2.detail.agedOff", in: app).label.hasPrefix("The sensor had already lost this reading's earliest minutes, up to "))
        both("31-log-partly-aged-off")
        back(app)
        open(1, in: app)
        let line = element("co2.detail.quality", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertTrue(line.label.hasPrefix("Bring the iPad near the sensor and open this room by "), line.label)
        both("32-log-waiting-with-its-date")
        back(app)
        open(2, in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertTrue(line.label.hasPrefix("Bring the iPad near the sensor and open this room soon"), line.label)
        both("33-log-waiting-past-its-date")
        back(app)
        open(3, in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "The sensor no longer holds this reading's minutes.")
        both("34-log-gone")
    }

    /// Build 84: a reading left running past the sensor's limit has stopped by itself at that date when the room
    /// opens, says so on its row and its page, and waits for its log.
    func test9BAReadingPastTheSensorsLimitStopsByItself() {
        let app = launch(["-uiTestingCO2Seed", "autostop", "-uiTestingAranetSilent"])
        let row = element("co2.pastSession.0", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("co2.stop", in: app).exists, "it no longer runs")
        XCTAssertTrue(element("co2.start", in: app).exists)
        XCTAssertTrue(row.label.contains("It stopped by itself on "), row.label)
        both("36-stopped-by-itself-list")
        open(0, in: app)
        let line = element("co2.detail.stoppedByItself", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertTrue(line.label.hasPrefix("It stopped by itself on "), line.label)
        XCTAssertTrue(line.label.hasSuffix(", when the sensor's memory was full."), line.label)
        let waits = element("co2.detail.quality", in: app)
        XCTAssertTrue(waits.label.hasPrefix("Bring the iPad near the sensor and open this room soon"), waits.label)
        both("37-stopped-by-itself-reading")
    }

    func test10RunningWithNoScanSaysToScanFirst() {
        let app = launch(["-uiTestingCO2Seed", "ten", "-uiTestingCO2NoRoomSize"])
        let coach = element("co2.coach.note", in: app)
        XCTAssertTrue(coach.waitUntilExists(timeout: 5))
        XCTAssertEqual(coach.label, "Scan the room first: the air exchange depends on its size.")
        XCTAssertFalse(element("co2.runningAirHint", in: app).exists)
        both("35-running-no-scan")
    }

    /// The question after a fall: asked once, on the screen's background, each answer does its one thing, and
    /// nothing is worked out until the person taps.
    func test9AFallAsksWhatHappened() {
        let app = launch(["-uiTestingCO2Seed", "falls"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 5))
        let question = element("co2.fall.question", in: app)
        let everyoneLeft = element("co2.fall.everyoneLeft", in: app)
        let airChanged = element("co2.fall.airChanged", in: app)
        let neither = element("co2.fall.neither", in: app)
        let peopleRow = element("co2.air.people", in: app)
        let airRow = element("co2.air.airRow", in: app)
        let workOut = element("co2.air.workOut", in: app)

        // Everyone left: a normal row, and nothing worked out.
        open(0, in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 5))
        XCTAssertTrue(question.label.hasPrefix("CO2 started falling around "), question.label)
        XCTAssertTrue(question.label.hasSuffix(". What happened?"), question.label)
        XCTAssertEqual(everyoneLeft.label, "Everyone Left")
        XCTAssertEqual(airChanged.label, "A Window, Door, or Fan Changed")
        XCTAssertEqual(neither.label, "Neither")
        XCTAssertFalse(peopleRow.exists)
        both("40-fall-question")
        everyoneLeft.tap()
        XCTAssertTrue(peopleRow.waitUntilExists(timeout: 5))
        XCTAssertFalse(question.exists)
        XCTAssertFalse(element("co2.air.result.0", in: app).exists, "it works out nothing by itself")
        both("41-fall-everyone-left")
        // Comes back with its row, and never asks again.
        back(app)
        open(0, in: app)
        XCTAssertTrue(peopleRow.waitUntilExists(timeout: 5), "the row is kept")
        XCTAssertFalse(question.exists, "never twice")
        // An ordinary row: it goes away, and the question stays away.
        element("co2.air.remove", in: app).tap()
        XCTAssertFalse(peopleRow.exists)
        XCTAssertFalse(question.exists, "removing the row doesn't ask again")
        back(app)

        // A window, door, or fan: a normal row.
        open(1, in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 5))
        airChanged.tap()
        XCTAssertTrue(airRow.waitUntilExists(timeout: 5))
        XCTAssertFalse(question.exists)
        both("42-fall-air-changed")
        back(app)
        open(1, in: app)
        XCTAssertTrue(airRow.waitUntilExists(timeout: 5))
        XCTAssertFalse(question.exists)
        back(app)

        // Neither: nothing added, and it stays away.
        open(2, in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 5))
        neither.tap()
        question.assertCloses("Neither: the question goes", staysGoneFor: 1)
        XCTAssertFalse(peopleRow.exists)
        XCTAssertFalse(airRow.exists)
        both("43-fall-neither")
        back(app)
        open(2, in: app)
        XCTAssertTrue(workOut.waitUntilExists(timeout: 5))
        XCTAssertFalse(question.exists, "stays away")
        back(app)

        // A rise with one odd reading in it: the form, and no question.
        open(3, in: app)
        XCTAssertTrue(workOut.waitUntilExists(timeout: 5))
        XCTAssertFalse(question.exists)
        both("44-no-fall-no-question")
    }

    /// A row already near the time: asks nothing.
    func test10ARowNearTheFallAsksNothing() {
        let app = launch(["-uiTestingCO2Seed", "falls"])
        XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 5))
        open(0, in: app)
        let question = element("co2.fall.question", in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 5))
        // When CO2 moved most: on this curve, within the fall.
        let add = element("co2.air.addAirChange", in: app)
        scrollTo(add, in: app)
        add.tap()
        XCTAssertTrue(element("co2.air.airRow", in: app).waitUntilExists(timeout: 5))
        for _ in 0..<4 { app.swipeDown() }
        XCTAssertFalse(question.exists, "a row already speaks of it")
    }
}
