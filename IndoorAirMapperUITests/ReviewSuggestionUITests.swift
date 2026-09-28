import XCTest

/// "Suggest a Spot" in the 3D review of the demo room: the suggested spots, Why here?, About this
/// guidance, and Use This Spot through to a saved sampler. Screenshots go to
/// SUGGESTION_SCREENSHOT_DIR when it is set, and are always attached.
@MainActor
final class ReviewSuggestionUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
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

    /// Every text in an element, its label, and its value.
    private func texts(of element: XCUIElement) -> [String] {
        [element.label, (element.value as? String) ?? ""] + element.descendants(matching: .any).allElementsBoundByIndex.flatMap { [$0.label, ($0.value as? String) ?? ""] }
    }

    private func assertNoForbiddenWords(in element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for text in texts(of: element) {
            XCTAssertFalse(text.contains("%"), "A percent sign in \(text)", file: file, line: line)
            XCTAssertFalse(text.range(of: #"\bAI\b"#, options: .regularExpression) != nil, "The word AI in \(text)", file: file, line: line)
            XCTAssertFalse(text.lowercased().contains("score"), "A score in \(text)", file: file, line: line)
        }
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: Tests

    func testSuggestASpotListsSpotsExplainsThemAndShowsTheGuidance() {
        let app = openDemoReview()
        element("review.segment.Samplers", in: app).tap()
        let suggest = element("review.suggest", in: app)
        XCTAssertTrue(suggest.waitForExistence(timeout: 5))
        suggest.tap()
        let type = app.buttons["AerosolSense"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()

        let first = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 20), "No suggested spot")
        XCTAssertTrue(first.label.hasPrefix("Best spot") || first.label.hasPrefix("Best available spot"), first.label)
        XCTAssertGreaterThan(first.label.count, "Best available spot".count + 10, "The row has the sentence: \(first.label)")
        XCTAssertTrue(element("review.suggestion.plate.0", in: app).waitForExistence(timeout: 5), "The ghost's plate")
        // A symbol name the OS does not have draws nothing and leaves a button looking broken.
        let symbols = element("review.suggestion.symbolCheck", in: app)
        XCTAssertTrue(symbols.waitForExistence(timeout: 5))
        XCTAssertEqual(symbols.label, "All present")
        XCTAssertTrue(element("review.suggestion.note", in: app).exists)
        // Let the camera finish framing the ghosts.
        sleep(1)
        capture("t28-ghosts-and-panel")
        let use = element("review.suggestion.use", in: app)
        XCTAssertTrue(use.exists, "Use This Spot is pinned under the list")
        XCTAssertGreaterThanOrEqual(use.frame.height, 50)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertTrue(use.isHittable, "Nothing covers Use This Spot in landscape")
        capture("t28-ghosts-and-panel-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        let panel = element("review.suggestion.panel", in: app)
        assertNoForbiddenWords(in: panel)

        element("review.suggestion.why.0", in: app).tap()
        let why = element("review.why", in: app)
        XCTAssertTrue(why.waitForExistence(timeout: 5))
        XCTAssertTrue(element("review.why.principle.1", in: app).waitForExistence(timeout: 5))
        let breathing = element("review.why.principle.1", in: app)
        XCTAssertTrue(breathing.label.contains("Breathing height"), breathing.label)
        XCTAssertTrue(["Fits", "Weak", "Not suggested", "Not known"].contains { breathing.label.contains($0) }, breathing.label)
        capture("t28-why-here")
        assertNoForbiddenWords(in: why)
        element("review.why.done", in: app).tap()
        XCTAssertFalse(why.waitForExistence(timeout: 2))

        let about = element("review.suggestion.about", in: app)
        for _ in 0..<5 where !(about.exists && about.isHittable) {
            panel.swipeUp()
        }
        about.tap()
        let aboutSheet = element("review.about", in: app)
        XCTAssertTrue(aboutSheet.waitForExistence(timeout: 5))
        XCTAssertTrue(element("review.about.version", in: app).label.contains("version 1"))
        XCTAssertTrue(element("review.about.principle.10", in: app).exists)
        capture("t28-about-guidance")
        assertNoForbiddenWords(in: aboutSheet)
    }

    func testUseThisSpotPlacesASamplerThatSaysTheAppSuggestedIt() {
        let app = openDemoReview()
        element("review.add", in: app).tap()
        let sampler = element("review.add.sampler", in: app)
        XCTAssertTrue(sampler.waitForExistence(timeout: 5))
        sampler.tap()
        let type = app.buttons["AerosolSense"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        let suggest = element("review.place.suggest", in: app)
        XCTAssertTrue(suggest.waitForExistence(timeout: 5))
        suggest.tap()

        let first = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.tap()
        let use = element("review.suggestion.use", in: app)
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        use.tap()

        let description = element("review.place.description", in: app)
        XCTAssertTrue(description.waitForExistence(timeout: 5), "The placement banner shows the ghost")
        XCTAssertNotNil(description.label.range(of: #"Intake \d+[.,]\d+ m above the floor"#, options: .regularExpression), description.label)
        XCTAssertTrue(element("review.place.nudge.up", in: app).exists, "The arrows are there to adjust it")
        XCTAssertFalse(use.isEnabled, "A spot in use cannot be used twice")
        capture("t28-use-this-spot")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertTrue(element("review.place.confirm", in: app).isHittable)
        capture("t28-use-this-spot-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)

        element("review.place.confirm", in: app).tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitForExistence(timeout: 5))
        samplerID.tap()
        samplerID.typeText("AS-301")
        element("review.place.sampler.save", in: app).tap()

        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        let placement = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Suggested by the app, confirmed by the user")).firstMatch
        for _ in 0..<5 where !(placement.exists && placement.isHittable) {
            inspector.swipeUp()
        }
        XCTAssertTrue(placement.waitForExistence(timeout: 3), "The inspector says the app suggested it")
        capture("t28-saved-suggested-sampler")
    }
}
