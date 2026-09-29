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

        // The guidance comes first in the results and is on the screen as soon as the run has ended.
        let guidance = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'placementTest.guidanceSummary.'")).firstMatch
        XCTAssertTrue(guidance.waitForExistence(timeout: 90), "no result shown")
        // The guidance is longer than the screen; the model's rows under it exist only once scrolled to.
        let status = element("placementTest.status", in: app)
        for _ in 0..<8 where !status.waitForExistence(timeout: 2) {
            element("placementTest.list", in: app).swipeUp()
        }
        XCTAssertTrue(status.waitForExistence(timeout: 5), "no status of the model shown")
        let statusText = status.label + " " + (status.value as? String ?? "")
        XCTAssertTrue(
            ["suggested", "reasonerUnavailable", "reasonerFailed", "answerRejected"].contains { statusText.contains($0) },
            statusText
        )
        // The count sits a few rows under the status and can still be under the edge of the screen.
        let candidateCount = element("placementTest.candidateCount", in: app)
        for _ in 0..<3 where !candidateCount.waitForExistence(timeout: 2) {
            element("placementTest.list", in: app).swipeUp()
        }
        XCTAssertTrue(candidateCount.exists, "no count of candidates shown")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "placement-test"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
