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
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"] + extraArguments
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
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: Contrast, measured from the screenshot

    private struct Pixels {
        let data: [UInt8]
        let width: Int
        let height: Int
        /// Pixels per point.
        let scale: CGFloat

        @MainActor init?(_ screenshot: XCUIScreenshot) {
            let image = screenshot.image
            guard let cgImage = image.cgImage, image.size.width > 0 else { return nil }
            let width = cgImage.width
            let height = cgImage.height
            self.width = width
            self.height = height
            scale = CGFloat(width) / image.size.width
            var buffer = [UInt8](repeating: 0, count: width * height * 4)
            let drawn: Bool = buffer.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            data = buffer
        }

        /// Relative luminance (WCAG 2) of the pixel at a point.
        func luminance(atX x: Int, y: Int) -> Double {
            let i = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
            func channel(_ value: UInt8) -> Double {
                let c = Double(value) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(data[i]) + 0.7152 * channel(data[i + 1]) + 0.0722 * channel(data[i + 2])
        }

        /// Every pixel's luminance inside a rectangle given in points.
        func luminances(in rect: CGRect) -> [Double] {
            var values: [Double] = []
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    values.append(luminance(atX: x, y: y))
                }
            }
            return values
        }
    }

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
        guard let pixels = Pixels(screenshot) else { return XCTFail("No pixels in the screenshot", file: file, line: line) }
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
            XCTAssertTrue(sampler.waitForExistence(timeout: 5))
            sampler.tap()
            let type = app.buttons["AerosolSense"]
            XCTAssertTrue(type.waitForExistence(timeout: 5))
            type.tap()
            element("review.place.suggest", in: app).tap()
            XCTAssertTrue(element("review.suggestion.row.0", in: app).waitForExistence(timeout: 20))
            let use = element("review.suggestion.use", in: app)
            expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: use)
            waitForExpectations(timeout: 10)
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
        XCTAssertTrue(suggest.waitForExistence(timeout: 5))
        suggest.tap()
        // One tap opens the menu: the whole row is its tap area.
        let type = app.buttons["AerosolSense"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()

        let first = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 20), "No suggested spot")
        XCTAssertTrue(first.label.hasPrefix("Best spot") || first.label.hasPrefix("Best available spot"), first.label)
        XCTAssertGreaterThan(first.label.count, "Best available spot".count + 10, "The row has the sentence: \(first.label)")
        XCTAssertTrue(element("review.suggestion.plate.0", in: app).waitForExistence(timeout: 5), "The ghost's plate")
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
        XCTAssertTrue(symbols.waitForExistence(timeout: 5))
        XCTAssertEqual(symbols.label, "All present")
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
        XCTAssertTrue(element("review.suggestion.note", in: app).exists, "The fixed note is under the list")
        about.tap()
        let aboutSheet = element("review.about", in: app)
        XCTAssertTrue(aboutSheet.waitForExistence(timeout: 5))
        // The version comes from the guidance table (3 since build-2's guidance update), so only its form is checked.
        let version = element("review.about.version", in: app).label
        XCTAssertNotNil(version.range(of: #"^generalGuidance, version \d+$"#, options: .regularExpression), version)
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
