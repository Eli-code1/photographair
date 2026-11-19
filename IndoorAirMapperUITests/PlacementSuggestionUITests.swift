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
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-uiTestingShowsDeveloper"]
        app.launch()
        XCTAssertTrue(element("projects.settingsButton", in: app).waitUntilExists(timeout: 10))
        element("projects.settingsButton", in: app).tap()
        element("settings.diagnosticsLink", in: app).tap()
        let link = element("diagnostics.placementTestLink", in: app)
        // The list has grown past the screen; its lower rows exist only once scrolled to.
        for _ in 0..<8 {
            guard !link.waitUntilExists(timeout: 2) else { break }
            element("diagnostics.list", in: app).swipeUp()
        }
        XCTAssertTrue(link.waitUntilExists(timeout: 5))
        link.tap()

        XCTAssertTrue(app.navigationBars["Placement suggestion test"].waitUntilExists(timeout: 5))
        XCTAssertTrue(element("placementTest.availability", in: app).waitUntilExists(timeout: 5))
        let run = element("placementTest.runButton", in: app)
        XCTAssertTrue(run.waitUntilExists(timeout: 5))
        // The demo project and its room are chosen automatically once they have loaded.
        let enabled = NSPredicate(format: "isEnabled == true")
        XCTAssertTrue(QuickWait.until(enabled, on: run, timeout: 10))
        run.tap()

        // The guidance comes first in the results and is on the screen as soon as the run has ended.
        let guidance = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'placementTest.guidanceSummary.'")).firstMatch
        XCTAssertTrue(guidance.waitUntilExists(timeout: 90), "no result shown")
        // The guidance is longer than the screen; the model's rows under it exist only once scrolled to.
        let status = element("placementTest.status", in: app)
        for _ in 0..<8 {
            guard !status.waitUntilExists(timeout: 2) else { break }
            element("placementTest.list", in: app).swipeUp()
        }
        XCTAssertTrue(status.waitUntilExists(timeout: 5), "no status of the model shown")
        let statusText = status.label + " " + (status.value as? String ?? "")
        XCTAssertTrue(
            ["suggested", "reasonerUnavailable", "reasonerFailed", "answerRejected"].contains { statusText.contains($0) },
            statusText
        )
        // The count sits a few rows under the status and can still be under the edge of the screen.
        let candidateCount = element("placementTest.candidateCount", in: app)
        for _ in 0..<3 {
            guard !candidateCount.waitUntilExists(timeout: 2) else { break }
            element("placementTest.list", in: app).swipeUp()
        }
        XCTAssertTrue(candidateCount.exists, "no count of candidates shown")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "placement-test"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
