import XCTest

/// Guidance version 4: a suggested spot shows which way the sampler should face, "Use This Spot"
/// keeps that facing, and turning it before saving is recorded. Screenshots go to
/// SUGGESTION_SCREENSHOT_DIR, upright.
@MainActor
final class ReviewSuggestedFacingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"],
           let png = ScreenPixels(screenshot)?.image.pngData() {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// Demo room, Add, Air Sampler, Apollo, Suggest a Spot.
    private func openSuggestions() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
        element("review.add", in: app).tap()
        element("review.add.sampler", in: app).tap()
        let type = app.buttons["Apollo"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        element("review.place.suggest", in: app).tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitForExistence(timeout: 20))
        sleep(2)
        return app
    }

    func testTheGhostsShowTheirFacingAndWhyHereExplainsIt() {
        let app = openSuggestions()
        let row = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(row.label.contains("Front"), row.label)
        capture("t32-ghosts-facing-portrait")
        element("review.view.top", in: app).tap()
        sleep(2)
        capture("t32-ghosts-facing-top")
        element("review.view.3d", in: app).tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        capture("t32-ghosts-facing-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)

        element("review.suggestion.why.0", in: app).tap()
        let facing = element("review.why.facing", in: app)
        let sheet = element("review.why", in: app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        for _ in 0..<6 where !(facing.exists && facing.isHittable) {
            sheet.swipeUp()
        }
        XCTAssertTrue(facing.exists)
        XCTAssertTrue(facing.label.contains("degrees off the front") || facing.label.contains("free in front"), facing.label)
        capture("t32-why-here-facing")
    }

    func testUseThisSpotKeepsTheFacingAndATurnIsRecorded() {
        let app = openSuggestions()
        element("review.suggestion.use", in: app).tap()
        XCTAssertTrue(element("review.place.description", in: app).waitForExistence(timeout: 5))
        capture("t32-use-this-spot-facing")
        element("review.place.confirm", in: app).tap()
        let facing = element("review.place.form.facing", in: app)
        XCTAssertTrue(facing.waitForExistence(timeout: 5))
        XCTAssertEqual(facing.label, "Facing: as suggested")
        element("review.place.form.cancel", in: app).tap()

        // Again, turned once before placing.
        element("review.add", in: app).tap()
        element("review.add.sampler", in: app).tap()
        app.buttons["Apollo"].tap()
        element("review.place.suggest", in: app).tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitForExistence(timeout: 20))
        element("review.suggestion.use", in: app).tap()
        let turn = element("review.place.turn.left", in: app)
        XCTAssertTrue(turn.waitForExistence(timeout: 5))
        turn.tap()
        element("review.place.confirm", in: app).tap()
        XCTAssertTrue(facing.waitForExistence(timeout: 5))
        XCTAssertEqual(facing.label, "Facing: turned from the suggested way")
        let samplerID = element("review.place.sampler.samplerID", in: app)
        samplerID.tap()
        samplerID.typeText("AP-32")
        element("review.place.sampler.save", in: app).tap()

        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Suggested, then turned by the user")).firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) {
            inspector.swipeUp()
        }
        XCTAssertTrue(row.exists, "The inspector says the facing was turned by the user")
        sleep(1)
        capture("t32-saved-sampler-facing-arrow")
    }
}
