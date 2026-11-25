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

    private func openDemoReview(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"] + extraArguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        return app
    }

    /// Every text and button title in an element. Not the values of scroll bars, whose "0%" is the
    /// system's, not the app's.
    private func texts(of element: XCUIElement) -> [String] {
        (element.descendants(matching: .staticText).allElementsBoundByIndex + element.descendants(matching: .button).allElementsBoundByIndex).map(\.label)
    }

    private func assertNoForbiddenWords(in element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for text in texts(of: element) {
            XCTAssertFalse(text.contains("%"), "A percent sign in \(text)", file: file, line: line)
            XCTAssertFalse(text.range(of: #"\bAI\b"#, options: .regularExpression) != nil, "The word AI in \(text)", file: file, line: line)
            XCTAssertFalse(text.lowercased().contains("score"), "A score in \(text)", file: file, line: line)
        }
    }

    private func capture(_ name: String, screenshot: XCUIScreenshot = XCUIScreen.main.screenshot()) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"] {
            // Saved upright, also in landscape.
            let png = ScreenPixels(screenshot)?.image.pngData() ?? screenshot.pngRepresentation
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: Contrast, measured from the screenshot

    private static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The most common value, rounded, so antialiased edges do not count.
    private static func dominant(_ values: [Double]) -> Double {
        var counts: [Int: Int] = [:]
        for value in values { counts[Int((value * 200).rounded()), default: 0] += 1 }
        return Double(counts.max { $0.value < $1.value }?.key ?? 0) / 200
    }

    /// Text on the button at least 4.5 to 1, the button on the panel at least 3 to 1.
    private func assertUseButtonContrast(_ use: XCUIElement, name: String, file: StaticString = #filePath, line: UInt = #line) {
        let screenshot = XCUIScreen.main.screenshot()
        capture(name, screenshot: screenshot)
        guard let pixels = ScreenPixels(screenshot) else { return XCTFail("No pixels in the screenshot", file: file, line: line) }
        let frame = use.frame
        let button = Self.dominant(pixels.luminances(in: frame.insetBy(dx: 8, dy: 8)))
        // The text is the pixel that differs most from the button inside its middle part.
        let middle = frame.insetBy(dx: frame.width * 0.2, dy: frame.height * 0.25)
        let text = pixels.luminances(in: middle).max { Self.contrast($0, button) < Self.contrast($1, button) } ?? button
        let panel = Self.dominant(pixels.luminances(in: CGRect(x: frame.minX, y: frame.maxY + 2, width: frame.width, height: 3)))
        let textRatio = Self.contrast(text, button)
        let buttonRatio = Self.contrast(button, panel)
        let summary = String(format: "%@: text on button %.2f to 1, button on panel %.2f to 1", name, textRatio, buttonRatio)
        let attachment = XCTAttachment(string: summary)
        attachment.name = name + "-ratios"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"] {
            try? (summary + "\n").write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        }
        XCTAssertGreaterThanOrEqual(textRatio, 4.5, summary, file: file, line: line)
        XCTAssertGreaterThanOrEqual(buttonRatio, 3, summary, file: file, line: line)
    }

    // MARK: Tests

    func testUseThisSpotHasEnoughContrastInLightAndDark() {
        // The app is opened once in each mode: dark mode is set at launch, so it is certain.
        for (name, arguments) in [("t28-use-contrast-light", [String]()), ("t28-use-contrast-dark", ["-uiTestingDarkMode"])] {
            let app = openDemoReview(extraArguments: arguments)
            element("review.add", in: app).tap()
            let sampler = element("review.add.sampler", in: app)
            XCTAssertTrue(sampler.waitUntilExists(timeout: 5))
            sampler.tap()
            let type = app.buttons["AerosolSense"]
            XCTAssertTrue(type.waitUntilExists(timeout: 5))
            type.tap()
            element("review.place.suggest", in: app).tap()
            XCTAssertTrue(element("review.suggestion.row.0", in: app).waitUntilExists(timeout: 20))
            let use = element("review.suggestion.use", in: app)
            XCTAssertTrue(QuickWait.until(NSPredicate(format: "isEnabled == true"), on: use, timeout: 10))
            sleep(1)
            assertUseButtonContrast(use, name: name)
            app.terminate()
        }
    }

    func testSuggestASpotListsSpotsExplainsThemAndShowsTheGuidance() {
        let app = openDemoReview()
        sleep(1)
        capture("t28-G-vent-and-sampler-labels")
        element("review.segment.Samplers", in: app).tap()
        let suggest = element("review.suggest", in: app)
        XCTAssertTrue(suggest.waitUntilExists(timeout: 5))
        suggest.tap()
        // One tap opens the menu: the whole row is its tap area.
        let type = app.buttons["AerosolSense"]
        XCTAssertTrue(type.waitUntilExists(timeout: 5))
        type.tap()

        let first = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(first.waitUntilExists(timeout: 20), "No suggested spot")
        // An AerosolSense cannot go on a tripod: no switch, one line instead (guidance version 5).
        XCTAssertFalse(element("review.suggestion.tripod", in: app).exists)
        XCTAssertEqual(element("review.suggestion.noTripod", in: app).label, "An AerosolSense stands on a surface; it can't go on a tripod.")
        XCTAssertTrue(first.label.hasPrefix("Best spot") || first.label.hasPrefix("Best available spot"), first.label)
        XCTAssertGreaterThan(first.label.count, "Best available spot".count + 10, "The row has the sentence: \(first.label)")
        XCTAssertTrue(element("review.suggestion.plate.0", in: app).waitUntilExists(timeout: 5), "The ghost's plate")
        // Each plate stands straight above its own spot.
        for index in 0..<3 {
            let plate = element("review.suggestion.plate.\(index)", in: app)
            let spot = element("review.suggestion.spot.\(index)", in: app)
            guard plate.exists, spot.exists else { continue }
            XCTAssertEqual(plate.frame.midX, spot.frame.midX, accuracy: 2, "Plate \(index) is over its spot")
            XCTAssertLessThan(plate.frame.midY, spot.frame.midY)
            XCTAssertLessThan(spot.frame.midY - plate.frame.midY, 80)
        }
        // A symbol name the OS does not have draws nothing and leaves a button looking broken.
        let symbols = element("review.suggestion.symbolCheck", in: app)
        XCTAssertTrue(symbols.waitUntilExists(timeout: 5))
        XCTAssertEqual(symbols.label, "All present")
        // Let the camera finish framing the ghosts.
        sleep(1)
        capture("t28-ghosts-and-panel")
        let use = element("review.suggestion.use", in: app)
        XCTAssertTrue(use.exists, "Place Here is pinned under the list")
        XCTAssertEqual(use.label, "Place Here", "Design batch C: in words, no icon (J28)")
        XCTAssertGreaterThanOrEqual(use.frame.height, 50)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertTrue(use.isHittable, "Nothing covers Place Here in landscape")
        capture("t28-ghosts-and-panel-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        let panel = element("review.suggestion.panel", in: app)
        assertNoForbiddenWords(in: panel)
        // Design batch C: no disclaimer (J23) and no Details fold; "Why here?" is on the row.
        XCTAssertFalse(element("review.suggestion.note", in: app).exists, "No disclaimer")
        XCTAssertFalse(element("review.suggestion.details.0", in: app).exists, "No Details fold")
        let whyButton = element("review.suggestion.why.0", in: app)
        app.scrollAboveUseBar(whyButton, in: panel)
        whyButton.tap()
        let why = element("review.why", in: app)
        XCTAssertTrue(why.waitUntilExists(timeout: 5))
        // Design batch C: the stand and the note sit above the principles now, so scroll to them.
        let principle = element("review.why.principle.1", in: app)
        for _ in 0..<4 {
            guard !principle.waitUntilExists(timeout: 2) else { break }
            why.swipeUp()
        }
        XCTAssertTrue(principle.exists)
        let breathing = element("review.why.principle.1", in: app)
        XCTAssertTrue(breathing.label.contains("Breathing height"), breathing.label)
        XCTAssertTrue(["Fits", "Weak", "Not suggested", "Not known"].contains { breathing.label.contains($0) }, breathing.label)
        capture("t28-why-here")
        assertNoForbiddenWords(in: why)
        element("review.why.done", in: app).tap()
        why.assertCloses("Why here? closes with Done", staysGoneFor: 2)

        // Design batch C (J27): no About This Guidance sheet; Why here? shows the principles per spot.
        // The list is short on an iPhone (half the screen, with Place Here pinned under it), so it
        // takes more swipes to reach its end there.
        let placeByHand = element("review.suggestion.placeByHand", in: app)
        for _ in 0..<8 where !(placeByHand.exists && placeByHand.isHittable) { panel.swipeUp() }
        XCTAssertFalse(element("review.suggestion.about", in: app).exists, "No About sheet")
        XCTAssertTrue(placeByHand.exists, "Place by Hand stays")
        capture("c-suggestion-panel-bottom")
    }

    func testUseThisSpotPlacesASamplerThatSaysTheAppSuggestedIt() {
        let app = openDemoReview()
        element("review.add", in: app).tap()
        let sampler = element("review.add.sampler", in: app)
        XCTAssertTrue(sampler.waitUntilExists(timeout: 5))
        sampler.tap()
        let type = app.buttons["AerosolSense"]
        XCTAssertTrue(type.waitUntilExists(timeout: 5))
        type.tap()
        let suggest = element("review.place.suggest", in: app)
        XCTAssertTrue(suggest.waitUntilExists(timeout: 5))
        suggest.tap()

        let first = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(first.waitUntilExists(timeout: 20))
        first.tap()
        let use = element("review.suggestion.use", in: app)
        XCTAssertTrue(use.waitUntilExists(timeout: 5))
        XCTAssertEqual(use.label, "Place Here")
        capture("c-suggestion-place-here")
        // Design batch C: Place Here in the panel puts it at the spot and opens its form at once.
        use.tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitUntilExists(timeout: 5))
        samplerID.tap()
        samplerID.typeText("AS-301")
        element("review.place.sampler.save", in: app).tap()

        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitUntilExists(timeout: 5))
        // Task b108 (the owner: "irrelevant"): the suggestion is kept in the saved record and the
        // export, never as an inspector row.
        let placement = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Suggested by the app")).firstMatch
        app.openDetails("review.inspector.details")
        let notes = inspector.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Notes")).firstMatch
        for _ in 0..<5 {
            guard !(notes.exists && notes.isHittable) else { break }
            inspector.swipeUp()
        }
        XCTAssertTrue(notes.waitUntilExists(timeout: 3), "the details are open to their last row")
        XCTAssertFalse(placement.exists, "No placement row in the inspector")
        capture("t28-saved-suggested-sampler")
    }
}
