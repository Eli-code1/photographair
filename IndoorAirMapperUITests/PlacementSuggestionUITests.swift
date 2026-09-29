import XCTest

/// Settings > Diagnostics > "Placement suggestion test" (Task 22b). On the simulator the on-device model may or may
/// not be available, so the test accepts either a result or the "not available" state, and checks the screen shows
/// the measured facts without crashing.
@MainActor
final class PlacementSuggestionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testPlacementTestScreenRunsOnTheDemoRoom() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        XCTAssertTrue(element("projects.settingsButton", in: app).waitForExistence(timeout: 10))
        element("projects.settingsButton", in: app).tap()
        element("settings.diagnosticsLink", in: app).tap()
        let link = element("diagnostics.placementTestLink", in: app)
        // The list has grown past the screen; its lower rows exist only once scrolled to.
        for _ in 0..<3 where !link.waitForExistence(timeout: 2) {
            element("diagnostics.list", in: app).swipeUp()
        }
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()

        XCTAssertTrue(app.navigationBars["Placement suggestion test"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("placementTest.availability", in: app).waitForExistence(timeout: 5))
        let run = element("placementTest.runButton", in: app)
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        // The demo project and its room are chosen automatically once they have loaded.
        let enabled = NSPredicate(format: "isEnabled == true")
        expectation(for: enabled, evaluatedWith: run)
        waitForExpectations(timeout: 10)
        run.tap()

        let status = element("placementTest.status", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 90), "no result shown")
        let statusText = status.label + " " + (status.value as? String ?? "")
        XCTAssertTrue(
            ["suggested", "reasonerUnavailable", "reasonerFailed", "answerRejected"].contains { statusText.contains($0) },
            statusText
        )
        XCTAssertTrue(element("placementTest.candidateCount", in: app).exists)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "placement-test"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
