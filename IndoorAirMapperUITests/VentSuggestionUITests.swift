import XCTest

/// Vent type suggestions: the Settings toggle and status row, the DEBUG test screen, and the
/// "How to Tell" help sheet.
@MainActor
final class VentSuggestionUITests: XCTestCase {
    /// Screenshots also land here so they can be looked at without opening the result bundle.
    private static let screenshotDirectory = "/private/tmp/claude-501/-Users-eli-Downloads-roomMapper/40d1203f-2a95-4f79-b178-556aa68ae0f4/scratchpad/t19"

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"]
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
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: Self.screenshotDirectory).appendingPathComponent("\(name).png"))
    }

    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !target.isHittable && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
    }

    private func openTestScreen(_ app: XCUIApplication) {
        element("projects.settingsButton", in: app).tap()
        let diagnostics = element("settings.diagnosticsLink", in: app)
        scrollTo(diagnostics, in: app)
        diagnostics.tap()
        let testLink = element("diagnostics.ventSuggestionTestLink", in: app)
        scrollTo(testLink, in: app)
        testLink.tap()
        XCTAssertTrue(element("ventTest.list", in: app).waitForExistence(timeout: 5))
    }

    func testSettingsHasTheToggleFooterAndStatusRow() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let toggle = element("settings.ventTypeSuggestionToggle", in: app)
        scrollTo(toggle, in: app)
        XCTAssertTrue(toggle.exists)
        XCTAssertTrue(app.staticTexts["Suggestions are made on this iPad. Room pictures go to the lab only after you check them."].exists)
        // Design batch E: System Status is in Settings, Diagnostics.
        let diagnostics = element("settings.diagnosticsLink", in: app)
        scrollTo(diagnostics, in: app)
        diagnostics.tap()
        element("settings.systemStatusLink", in: app).tap()
        let row = element("systemStatus.row.ventTypeSuggestions", in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testTestScreenShowsThreeRuleResults() {
        let app = launch()
        openTestScreen(app)
        for index in 0..<3 {
            let rules = element("ventTest.rules.sample\(index)", in: app)
            scrollTo(rules, in: app)
            XCTAssertTrue(rules.exists, "missing rules result \(index)")
        }
    }

    func testTestScreenOpensAndClosesFiveTimes() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let diagnostics = element("settings.diagnosticsLink", in: app)
        scrollTo(diagnostics, in: app)
        diagnostics.tap()
        for _ in 0..<5 {
            let testLink = element("diagnostics.ventSuggestionTestLink", in: app)
            scrollTo(testLink, in: app)
            testLink.tap()
            XCTAssertTrue(element("ventTest.rules.sample0", in: app).waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(element("diagnostics.ventSuggestionTestLink", in: app).waitForExistence(timeout: 5)
                || element("diagnostics.ventSuggestionTestLink", in: app).exists)
        }
    }

    func testSuggestionRowAndHowToTellSheet() {
        let app = launch()
        openTestScreen(app)
        let because = element("ventSuggestion.because", in: app)
        scrollTo(because, in: app)
        XCTAssertTrue(because.exists)
        XCTAssertTrue(element("ventSuggestion.source", in: app).exists)
        screenshot("vent-suggestion-row", of: app)

        let none = element("ventSuggestion.none", in: app)
        scrollTo(none, in: app)
        XCTAssertTrue(none.exists)

        element("ventHelp.button", in: app).tap()
        XCTAssertTrue(element("ventHelp.sheet", in: app).waitForExistence(timeout: 5))
        for type in ["supply", "returnAir", "exhaust", "unknown"] {
            let entry = element("ventHelp.entry.\(type)", in: app)
            scrollTo(entry, in: app)
            XCTAssertTrue(entry.exists, "missing help for \(type)")
        }
        app.swipeDown(velocity: .fast)
        screenshot("vent-help-sheet-end", of: app)
        element("ventHelp.doneButton", in: app).tap()
        XCTAssertFalse(element("ventHelp.sheet", in: app).waitForExistence(timeout: 2))
    }

    func testHelpSheetTop() {
        let app = launch()
        openTestScreen(app)
        let button = element("ventHelp.button", in: app)
        scrollTo(button, in: app)
        button.tap()
        XCTAssertTrue(element("ventHelp.entry.supply", in: app).waitForExistence(timeout: 5))
        screenshot("vent-help-sheet", of: app)
    }
}
