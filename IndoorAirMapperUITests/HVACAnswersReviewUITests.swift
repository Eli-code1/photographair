import XCTest

/// Task 33b: a vent placed by hand in the 3D review is kept as an answer; Settings counts it.
@MainActor
final class HVACAnswersReviewUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Opens Settings, the answers screen, reads the "Added by hand" count, and goes back to the projects.
    private func addedByHandCount(in app: XCUIApplication, screenshot: String? = nil) -> Int {
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        // Design batch E: the learned answers are in Settings, Diagnostics.
        element("settings.diagnosticsLink", in: app).tap()
        let link = element("settings.hvacAnswersLink", in: app)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        let row = element("hvacAnswers.count.Added by hand", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        sleep(1)
        let count = Int(row.value as? String ?? "") ?? -1
        if let screenshot { attachScreenshot(screenshot, of: app) }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let done = app.navigationBars.buttons["Done"]
        if done.waitForExistence(timeout: 2) { done.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        return count
    }

    func testAVentAddedByHandInTheReviewIsCountedInSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes"]
        app.launch()
        XCTAssertTrue(element("projects.card.Demo Classroom", in: app).waitForExistence(timeout: 10))
        let before = addedByHandCount(in: app)
        XCTAssertGreaterThanOrEqual(before, 0)

        element("projects.card.Demo Classroom", in: app).tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitForExistence(timeout: 5))
        hvac.tap()
        let supply = app.buttons["Supply"]
        XCTAssertTrue(supply.waitForExistence(timeout: 5))
        supply.tap()
        element("review.debug.lookUpFromInside", in: app).tap()
        let probe = element("review.probe.ceiling", in: app)
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        element("review.place.confirm", in: app).tap()
        let save = element("review.place.hvac.save", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitForExistence(timeout: 10), "the saved vent is selected")
        sleep(1)

        // Back to the projects: Close the review, then back from the room and the project.
        app.navigationBars.buttons["Close"].tap()
        for _ in 0..<3 {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if element("projects.settingsButton", in: app).exists { break }
            if back.exists { back.tap() }
            sleep(1)
        }
        let after = addedByHandCount(in: app, screenshot: "t33b-settings-after-review-vent")
        XCTAssertEqual(after, before + 1, "one answer more under Added by hand")
    }
}
