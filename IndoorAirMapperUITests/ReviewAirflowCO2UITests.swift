import XCTest

/// Build 79: the room's fresh air from its CO2 reading on the Airflow tab of Review in 3D, with a link to
/// the reading. Made-up readings (`-uiTestingCO2Seed`): "past" has answers, "falls" has readings and none.
/// Pictures go to AIRFLOW_CO2_SCREENSHOT_DIR when it is set (TEST_RUNNER_ in front of it on the xcodebuild side).
@MainActor
final class ReviewAirflowCO2UITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func settle() {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the layout settles")], timeout: 1.5)
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["AIRFLOW_CO2_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// The screen standing, then on its side, then standing again. Nothing is checked on its side,
    /// so a run without AIRFLOW_CO2_SCREENSHOT_DIR (the full suite) takes the standing picture at
    /// once and skips the turn and the pauses that only make the pictures sharp.
    private func both(_ name: String) {
        guard ProcessInfo.processInfo.environment["AIRFLOW_CO2_SCREENSHOT_DIR"] != nil else {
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

    private func openAirflowTab(seed: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingCO2Seed", seed]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 20))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitUntilExists(timeout: 10))
        review.tap()
        let tab = element("review.segment.Airflow", in: app)
        XCTAssertTrue(tab.waitUntilExists(timeout: 10))
        tab.tap()
        XCTAssertTrue(app.switches["review.airflowToggle"].waitUntilExists(timeout: 5))
        return app
    }

    func testTheNewestAnswerShowsWithALinkThatOpensItsReading() {
        let app = openAirflowTab(seed: "past")
        // The newest reading whose numbers fit has a change of air: two lines, each with its times.
        let answer = element("review.airflowCO2Answer", in: app)
        XCTAssertTrue(answer.waitUntilExists(timeout: 10))
        XCTAssertTrue(answer.label.contains(": about 1.1 air changes an hour"), answer.label)
        XCTAssertTrue(element("review.airflowCO2Answer.1", in: app).label.contains(": about 3.0 air changes an hour"))
        XCTAssertTrue(app.staticTexts["A room's worth of fresh air about every 55 minutes."].exists, "the detail, without liters a second")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "L/s")).firstMatch.exists, "no liters a second on the screen")
        // Task b85j: the CERN line goes only with the CO2 page's beta section.
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists)
        let link = element("review.airflowCO2Link", in: app)
        XCTAssertTrue(link.exists)
        XCTAssertEqual(link.label, "View CO2 Reading")
        // No number in the legend over the room.
        let legend = element("review.airflowLegend", in: app)
        if legend.exists { XCTAssertNil(legend.label.rangeOfCharacter(from: .decimalDigits), legend.label) }
        both("01-airflow-with-co2-answer")

        let headline = answer.label
        for _ in 0..<4 {
            guard !link.isHittable else { break }
            element("review.airflowEstimateNotice", in: app).swipeUp()
        }
        link.tap()
        let opened = element("co2.air.result.0", in: app)
        XCTAssertTrue(opened.waitUntilExists(timeout: 10), "the link opens the reading")
        XCTAssertEqual(opened.label, headline, "the same reading, worded the same")
        both("02-co2-reading-from-airflow")
    }

    /// Task b85j: the newest reading with a rate from the new method, worded as on its CO2 page.
    func testTheNewAnswerShowsAsOnTheCO2Page() {
        let app = openAirflowTab(seed: "exchange")
        let answer = element("review.airflowCO2Answer", in: app)
        XCTAssertTrue(answer.waitUntilExists(timeout: 10))
        XCTAssertTrue(answer.label.hasPrefix("About "), answer.label)
        XCTAssertTrue(element("review.airflowCO2Answer.line.0", in: app).label.contains("ppm of CO2"), element("review.airflowCO2Answer.line.0", in: app).label)
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists)
        both("04-airflow-with-the-new-answer")
        let headline = answer.label
        let link = element("review.airflowCO2Link", in: app)
        for _ in 0..<4 {
            guard !link.isHittable else { break }
            element("review.airflowEstimateNotice", in: app).swipeUp()
        }
        link.tap()
        let opened = element("co2.air.result.0", in: app)
        XCTAssertTrue(opened.waitUntilExists(timeout: 10), "the link opens the reading")
        XCTAssertEqual(opened.label, headline, "the same reading, worded the same")
        both("05-co2-reading-from-airflow-new-answer")
    }

    func testARoomWithoutAnAnswerShowsNothingAboutCO2() {
        let app = openAirflowTab(seed: "falls")
        settle()
        XCTAssertFalse(element("review.airflowCO2Answer", in: app).exists)
        XCTAssertFalse(element("review.airflowCO2Link", in: app).exists)
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists)
        both("03-airflow-without-co2-answer")
    }
}
