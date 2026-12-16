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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        element("review.add", in: app).tap()
        element("review.add.sampler", in: app).tap()
        let type = app.buttons["Apollo"]
        XCTAssertTrue(type.waitUntilExists(timeout: 5))
        type.tap()
        element("review.place.suggest", in: app).tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitUntilExists(timeout: 20))
        sleep(2)
        return app
    }

    func testTheGhostsShowTheirFacingAndWhyHereExplainsIt() {
        let app = openSuggestions()
        // Design batch C: the facing line is in Why here? (checked below); the row has one line.
        XCTAssertFalse(element("review.suggestion.details.0", in: app).exists)
        capture("t32-ghosts-facing-portrait-b")
        assertArrowsStandOutFromTheFloor(in: app, name: "portrait")
        element("review.view.top", in: app).tap()
        sleep(2)
        capture("t32-ghosts-facing-top-b")
        assertArrowsStandOutFromTheFloor(in: app, name: "top")
        element("review.view.3d", in: app).tap()
        // A picture only, nothing is checked on its side: taken when SUGGESTION_SCREENSHOT_DIR is set.
        if ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"] != nil {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(3)
            capture("t32-ghosts-facing-landscape-b")
            XCUIDevice.shared.orientation = .portrait
            sleep(2)
        }

        let why = element("review.suggestion.why.0", in: app)
        app.scrollAboveUseBar(why, in: element("review.suggestion.panel", in: app))
        why.tap()
        let facing = element("review.why.facing", in: app)
        let sheet = element("review.why", in: app)
        XCTAssertTrue(sheet.waitUntilExists(timeout: 5))
        for _ in 0..<6 {
            guard !(facing.exists && facing.isHittable) else { break }
            sheet.swipeUp()
        }
        XCTAssertTrue(facing.exists)
        XCTAssertTrue(facing.label.contains("degrees off the front") || facing.label.contains("free in front"), facing.label)
        capture("t32-why-here-facing-b")
    }

    func testUseThisSpotKeepsTheFacingAndATurnIsRecorded() {
        let app = openSuggestions()
        // Design batch C: the best spot is already where the ghost stands; Place Here opens the form.
        XCTAssertTrue(element("review.place.description", in: app).waitUntilExists(timeout: 5))
        capture("c-suggestion-ghost-at-best-spot")
        element("review.suggestion.use", in: app).tap()
        // Task b108 (the owner: "irrelevant"): the form has no facing line; the saved record keeps who chose it.
        let facing = element("review.place.form.facing", in: app)
        XCTAssertTrue(element("review.place.sampler.samplerID", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(facing.exists, "no Facing: as suggested line")
        element("review.place.form.cancel", in: app).tap()

        // Again, turned once before placing.
        element("review.add", in: app).tap()
        element("review.add.sampler", in: app).tap()
        app.buttons["Apollo"].tap()
        element("review.place.suggest", in: app).tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitUntilExists(timeout: 20))
        // Design batch C: turned with the dial (the turn buttons went).
        let dial = element("review.place.dial", in: app)
        XCTAssertTrue(dial.waitUntilExists(timeout: 5))
        let before = dial.value as? String
        dial.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: dial.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)))
        if dial.value as? String == before {
            dial.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: dial.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        }
        // Task b80 (item 17): with the panel open, its Place Here is the one on screen.
        XCTAssertFalse(element("review.place.confirm", in: app).exists, "one Place Here while the panel shows")
        element("review.suggestion.use", in: app).tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitUntilExists(timeout: 5))
        XCTAssertFalse(facing.exists, "no turned from the suggested way line")
        samplerID.tap()
        samplerID.typeText("AP-32")
        element("review.place.sampler.save", in: app).tap()

        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitUntilExists(timeout: 5))
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Suggested, then turned by the user")).firstMatch
        app.openDetails("review.inspector.details")
        let notes = inspector.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Notes")).firstMatch
        for _ in 0..<5 {
            guard !(notes.exists && notes.isHittable) else { break }
            inspector.swipeUp()
        }
        XCTAssertTrue(notes.exists, "the details are open to their last row")
        XCTAssertFalse(row.exists, "Task b108: no facing history row in the inspector")
        sleep(1)
        capture("t32-saved-sampler-facing-arrow-b")
    }

    /// The line review of 2026-12-16: a suggested spot's ring is drawn as seen from above, not only from under the floor.
    /// Round the middle of its band, centered where the ghost draws it, its purple (blue well over green) shows at most
    /// of the points nothing covers. Points under the plates and controls are skipped by id; one may still lie behind
    /// the window or the device in the scene, so the check asks for half: a ring wound to face the floor showed at none
    /// of eight.
    func testASuggestedSpotsRingShowsFromAbove() {
        let app = openSuggestions()
        guard let pixels = ScreenPixels(XCUIScreen.main.screenshot()) else { return XCTFail("no pixels") }
        capture("ring-from-above")
        let view = element("review.scene", in: app).frame
        let covers = ["review.place.banner", "review.suggestion.plate.0", "review.suggestion.plate.1", "review.suggestion.plate.2", "review.viewMode"]
            .map { element($0, in: app) }.filter(\.exists).map { $0.frame.insetBy(dx: -8, dy: -8) }
        var shown: [Int] = []
        var measured = 0
        var skipped: [String] = []
        for point in 0..<8 {
            let probe = element("review.debug.ring.\(point)", in: app)
            guard probe.exists else { skipped.append("\(point) missing"); continue }
            let middle = CGPoint(x: probe.frame.midX, y: probe.frame.midY)
            guard view.insetBy(dx: 20, dy: 20).contains(middle) else { skipped.append("\(point) out of view"); continue }
            guard !covers.contains(where: { $0.contains(middle) }) else { skipped.append("\(point) under a plate or control"); continue }
            measured += 1
            let scale = pixels.scale
            var purple = 0
            for y in Int((middle.y - 3) * scale)..<Int((middle.y + 3) * scale) {
                for x in Int((middle.x - 3) * scale)..<Int((middle.x + 3) * scale) {
                    guard x >= 0, y >= 0, x < pixels.width, y < pixels.height else { continue }
                    let i = (y * pixels.width + x) * 4
                    if Int(pixels.data[i + 2]) - Int(pixels.data[i + 1]) > 40 { purple += 1 }
                }
            }
            if purple >= 2 { shown.append(point) }
        }
        let summary = "ring shown at \(shown) of \(measured) measured, skipped \(skipped)"
        let attachment = XCTAttachment(string: summary)
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThanOrEqual(measured, 2, "too few ring points could be measured: \(summary)")
        XCTAssertGreaterThanOrEqual(shown.count * 2, measured, summary)
    }

    /// Each floor arrow against the floor around it, from the screenshot's pixels: the arrow's
    /// darkest part (its outline) at least 3 to 1 against the most common color around it.
    private func assertArrowsStandOutFromTheFloor(in app: XCUIApplication, name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let pixels = ScreenPixels(XCUIScreen.main.screenshot()) else { return XCTFail("no pixels", file: file, line: line) }
        let view = element("review.scene", in: app).frame
        let covers = ["review.place.banner", "review.suggestion.plate.0", "review.suggestion.plate.1", "review.suggestion.plate.2", "review.viewMode"]
            .map { element($0, in: app) }.filter(\.exists).map { $0.frame.insetBy(dx: -24, dy: -24) }
        var measured = 0
        for index in 0..<3 {
            let probe = element("review.debug.arrow.\(index)", in: app)
            guard probe.exists else { continue }
            let middle = CGPoint(x: probe.frame.midX, y: probe.frame.midY)
            guard view.insetBy(dx: 30, dy: 30).contains(middle), !covers.contains(where: { $0.contains(middle) }) else { continue }
            let around = pixels.luminances(in: CGRect(x: middle.x - 30, y: middle.y - 30, width: 60, height: 60))
            let inner = pixels.luminances(in: CGRect(x: middle.x - 8, y: middle.y - 8, width: 16, height: 16))
            var counts: [Int: Int] = [:]
            for value in around { counts[Int((value * 100).rounded()), default: 0] += 1 }
            let floor = Double(counts.max { $0.value < $1.value }?.key ?? 0) / 100
            guard let darkest = inner.min() else { continue }
            let ratio = (max(floor, darkest) + 0.05) / (min(floor, darkest) + 0.05)
            let summary = String(format: "%@ arrow %d: %.2f to 1 against the floor", name, index, ratio)
            let attachment = XCTAttachment(string: summary)
            attachment.lifetime = .keepAlways
            add(attachment)
            if let directory = ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"] {
                let url = URL(fileURLWithPath: directory).appendingPathComponent("t32-arrow-contrast-b.txt")
                let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                try? (old + summary + "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            XCTAssertGreaterThanOrEqual(ratio, 3, summary, file: file, line: line)
            measured += 1
        }
        XCTAssertGreaterThan(measured, 0, "\(name): no arrow could be measured", file: file, line: line)
    }
}
