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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-uiTestingCO2Seed", seed]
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

    /// Fix round 2: the "past" seed's readings were all worked out by CAiMIRA before the new method, so none of
    /// them is the room's answer here: no number and no link.
    func testReadingsWorkedOutBeforeTheNewMethodShowNoAnswer() {
        let app = openAirflowTab(seed: "past")
        settle()
        XCTAssertFalse(element("review.airflowCO2Answer", in: app).exists)
        XCTAssertFalse(element("review.airflowCO2Link", in: app).exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "air changes an hour")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists)
        // No number in the legend over the room.
        let legend = element("review.airflowLegend", in: app)
        if legend.exists { XCTAssertNil(legend.label.rangeOfCharacter(from: .decimalDigits), legend.label) }
        both("4A-airflow-old-readings-no-answer")
    }

    /// Task b85j: the newest reading with a rate from the new method, worded as on its CO2 page.
    func testTheNewAnswerShowsAsOnTheCO2Page() {
        let app = openAirflowTab(seed: "exchange")
        let answer = element("review.airflowCO2Answer", in: app)
        XCTAssertTrue(answer.waitUntilExists(timeout: 10))
        // Task b97 fix round 1 (M2): "About" means a rough answer only; this firm one says the number.
        XCTAssertFalse(answer.label.hasPrefix("About "), answer.label)
        XCTAssertTrue(answer.label.contains("CO2 dilution"), answer.label)
        XCTAssertTrue(answer.label.contains(" per hour"), answer.label)
        XCTAssertTrue(element("review.airflowCO2Footer", in: app).label.contains("The outdoor share is unknown."))
        // Build 105: the same value rows as the CO2 page.
        XCTAssertTrue(element("review.airflowCO2Incoming", in: app).label.contains("ppm CO2"), element("review.airflowCO2Incoming", in: app).label)
        XCTAssertFalse(app.staticTexts["Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."].exists)
        // No number in the legend over the room.
        let legend = element("review.airflowLegend", in: app)
        if legend.exists { XCTAssertNil(legend.label.rangeOfCharacter(from: .decimalDigits), legend.label) }
        both("48-airflow-with-the-new-answer")
        let headline = answer.label
        let link = element("review.airflowCO2Link", in: app)
        for _ in 0..<4 {
            guard !link.isHittable else { break }
            element("review.airflowEstimateNotice", in: app).swipeUp()
        }
        link.tap()
        let opened = element("co2.air.result.0", in: app)
        XCTAssertTrue(opened.waitUntilExists(timeout: 10), "the link opens the reading")
        // Task b97: on the reading's page the answer is a white label and value row; the same number.
        let number = headline.split(separator: " ").first { $0.first?.isNumber ?? false }.map(String.init) ?? headline
        XCTAssertTrue(opened.label.contains("\(number) per hour"), "the same reading: \(opened.label) for \(headline)")
        both("49-co2-reading-from-airflow-new-answer")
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
