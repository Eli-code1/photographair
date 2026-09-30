import XCTest

/// Task 45: placing in the 3D review is easy, also on the ceiling. The demo room, with the DEBUG
/// probes at known model spots; every tap and drag goes through the app's real gesture view.
/// Screenshots go to REVIEW_SCREENSHOT_DIR when it is set.
@MainActor
final class ReviewPlanPlacingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes"] + extra
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
        return app
    }

    private func addVent(_ type: String, in app: XCUIApplication) {
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitForExistence(timeout: 5))
        hvac.tap()
        let choice = app.buttons[type]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitForExistence(timeout: 5))
    }

    private func addSampler(_ type: String, in app: XCUIApplication) {
        element("review.add", in: app).tap()
        let sampler = element("review.add.sampler", in: app)
        XCTAssertTrue(sampler.waitForExistence(timeout: 5))
        sampler.tap()
        let choice = app.buttons[type]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitForExistence(timeout: 5))
    }

    private func probe(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let probe = element("review.probe.\(name)", in: app)
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "No probe \(name) on screen", file: file, line: line)
        return probe
    }

    private func description(in app: XCUIApplication) -> String {
        let text = element("review.place.description", in: app)
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        return text.label
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["REVIEW_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: 1 and 2: the ceiling from Top

    func testAVentGoesOnTheCeilingFromTopWithOneTap() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        sleep(1)
        addVent("Return", in: app)
        // From Top a vent starts on the ceiling.
        XCTAssertTrue(app.buttons["Ceiling"].isSelected, "Ceiling is chosen at the start in Top")
        capture("t45-top-ceiling-chosen-portrait")

        probe("ceilingPlan", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(description(in: app), "On Ceiling, 3.00 m above the floor")
        capture("t45-top-vent-on-ceiling-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertEqual(description(in: app), "On Ceiling, 3.00 m above the floor")
        capture("t45-top-vent-on-ceiling-landscape")

        // In 3D the ceiling stays drawn, see-through, while it is the target.
        element("review.view.3d", in: app).tap()
        sleep(1)
        capture("t45-3d-ceiling-see-through-landscape")

        element("review.place.confirm", in: app).tap()
        let save = element("review.place.hvac.save", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertFalse(element("review.place.banner", in: app).waitForExistence(timeout: 2), "Saved, the ghost is gone")
    }

    func testATapOutsideTheWallsIsRefusedWithOnePlainLine() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        sleep(1)
        addVent("Supply", in: app)
        // The top left corner of the view is outside the walls of the framed room.
        element("review.scene", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.2)).tap()
        let message = element("review.place.message", in: app)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertEqual(message.label, "That spot is outside the walls. Tap inside the room.")
    }
}
