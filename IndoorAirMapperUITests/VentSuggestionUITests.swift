import XCTest

/// Vent type suggestions: the Settings toggle and status row, the DEBUG test screen, and the
/// "How to Tell" help sheet.
@MainActor
final class VentSuggestionUITests: XCTestCase {
    /// Screenshots also land in TEST_RUNNER_ANNOTATE_SCREENSHOT_DIR when that is set, so they can be looked at without
    /// opening the result bundle (as in `AnnotateFormsUITests`).
    private static let screenshotDirectory = ProcessInfo.processInfo.environment["ANNOTATE_SCREENSHOT_DIR"]

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-uiTestingShowsDeveloper"]
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func screenshot(_ name: String, of app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = Self.screenshotDirectory else { return }
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }

    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !target.isHittable && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
    }

    /// Settings has the toggle, its footer and the System Status row (in Diagnostics, design batch E);
    /// the test screen opens and closes five times; it shows the three rule results, the suggestion
    /// row, and the "How to Tell" sheet from its top to its end. (Five tests until build 83, one
    /// after the other on one launch.)
    func testSettingsTheTestScreenAndTheHowToTellSheet() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let toggle = element("settings.ventTypeSuggestionToggle", in: app)
        scrollTo(toggle, in: app)
        XCTAssertTrue(toggle.exists, "settings: the toggle")
        XCTAssertTrue(app.staticTexts["Suggestions are made on this iPad. Room pictures upload to LabKey only after you approve them."].exists, "settings: the footer")
        app.openDiagnosticsFromSettings()
        app.developerRow("settings.systemStatusLink").tap()
        let row = element("systemStatus.row.ventTypeSuggestions", in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "settings: the System Status row")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // The test screen opens and closes five times.
        for round in 1...5 {
            let testLink = element("diagnostics.ventSuggestionTestLink", in: app)
            scrollTo(testLink, in: app)
            testLink.tap()
            XCTAssertTrue(element("ventTest.rules.sample0", in: app).waitUntilExists(timeout: 5), "five times: round \(round) opens")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(element("diagnostics.ventSuggestionTestLink", in: app).waitUntilExists(timeout: 5)
                || element("diagnostics.ventSuggestionTestLink", in: app).exists, "five times: round \(round) closes")
        }

        // Three rule results.
        let testLink = element("diagnostics.ventSuggestionTestLink", in: app)
        scrollTo(testLink, in: app)
        testLink.tap()
        XCTAssertTrue(element("ventTest.list", in: app).waitUntilExists(timeout: 5), "test screen: the list")
        for index in 0..<3 {
            let rules = element("ventTest.rules.sample\(index)", in: app)
            scrollTo(rules, in: app)
            XCTAssertTrue(rules.exists, "missing rules result \(index)")
        }

        // The suggestion row and the "How to Tell" sheet.
        let because = element("ventSuggestion.because", in: app)
        scrollTo(because, in: app)
        XCTAssertTrue(because.exists, "suggestion row: because")
        XCTAssertTrue(element("ventSuggestion.source", in: app).exists, "suggestion row: the source")
        screenshot("vent-suggestion-row", of: app)

        let none = element("ventSuggestion.none", in: app)
        scrollTo(none, in: app)
        XCTAssertTrue(none.exists, "suggestion row: none")

        let button = element("ventHelp.button", in: app)
        scrollTo(button, in: app)
        button.tap()
        XCTAssertTrue(element("ventHelp.sheet", in: app).waitUntilExists(timeout: 5), "help: the sheet")
        XCTAssertTrue(element("ventHelp.entry.supply", in: app).waitUntilExists(timeout: 5), "help: the top entry")
        screenshot("vent-help-sheet", of: app)
        for type in ["supply", "returnAir", "exhaust", "unknown"] {
            let entry = element("ventHelp.entry.\(type)", in: app)
            scrollTo(entry, in: app)
            XCTAssertTrue(entry.exists, "missing help for \(type)")
        }
        app.swipeDown(velocity: .fast)
        screenshot("vent-help-sheet-end", of: app)
        element("ventHelp.doneButton", in: app).tap()
        element("ventHelp.sheet", in: app).assertCloses("help: the sheet closes", staysGoneFor: 2)
    }
}
