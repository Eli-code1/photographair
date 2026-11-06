import XCTest

/// The sampler model illustrations (Task 17): the DEBUG preview under Diagnostics, and the demo
/// room review with both samplers drawn at true scale. The capture tests save screenshots for
/// review by eye when SAMPLER_SCREENSHOT_DIR is set.
@MainActor
final class SamplerModelUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func launch(seedDemo: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"] + (seedDemo ? ["-seedDemoProject"] : [])
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SAMPLER_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func openPreview(in app: XCUIApplication) {
        element("projects.settingsButton", in: app).tap()
        let diagnostics = element("settings.diagnosticsLink", in: app)
        XCTAssertTrue(diagnostics.waitUntilExists(timeout: 5))
        diagnostics.tap()
        let link = element("diagnostics.samplerPreviewLink", in: app)
        for _ in 0..<4 {
            guard !(link.exists && link.isHittable) else { break }
            element("diagnostics.list", in: app).swipeUp()
        }
        XCTAssertTrue(link.waitUntilExists(timeout: 5))
        link.tap()
        XCTAssertTrue(element("samplerPreview.model", in: app).waitUntilExists(timeout: 10))
    }

    func testPreviewOpensAndCloses() {
        let app = launch()
        openPreview(in: app)
        XCTAssertTrue(app.navigationBars["Sampler Model Preview"].exists)
        app.segmentedControls.buttons["Thermo Fisher AerosolSense"].tap()
        XCTAssertTrue(element("samplerPreview.model", in: app).waitUntilExists(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("diagnostics.list", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("samplerPreview.model", in: app).exists)
    }

    func testCaptureModelViews() {
        let app = launch()
        openPreview(in: app)
        for (kind, title) in [("apollo", "InBio Apollo"), ("aerosolsense", "Thermo Fisher AerosolSense")] {
            app.segmentedControls.buttons[title].tap()
            for view in ["front", "threeQuarter", "side", "back"] {
                element("samplerPreview.view.\(view)", in: app).tap()
                sleep(1)
                capture("model-\(kind)-\(view)")
            }
        }
    }

    /// Two-finger drags bring the sampler to the middle of the scene, then pinches zoom in on it.
    func testCaptureReviewWithBothSamplers() throws {
        let app = launch(seedDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-105", in: app).waitUntilExists(timeout: 10))
        sleep(2)
        capture("review-perspective-both-samplers")
        element("review.view.top", in: app).tap()
        sleep(2)
        capture("review-top-object-icons")

        for samplerID in ["AE-104", "AE-105"] {
            element("review.resetButton", in: app).tap()
            sleep(1)
            let scene = element("review.scene", in: app)
            let marker = element("review.marker.\(samplerID)", in: app)
            for _ in 0..<(samplerID == "AE-105" ? 6 : 4) {
                guard marker.exists else { break }
                let center = CGPoint(x: scene.frame.midX, y: scene.frame.midY)
                let target = CGPoint(x: marker.frame.midX, y: marker.frame.midY)
                // The scene moves a little faster than the fingers, so move them part of the way.
                let offset = CGVector(dx: (center.x - target.x) * 0.55, dy: (center.y - target.y) * 0.55)
                try MultiTouchSynthesizer.drag(fingersAt: [CGPoint(x: center.x - 60, y: center.y), CGPoint(x: center.x + 60, y: center.y)], by: offset)
                sleep(1)
                scene.pinch(withScale: 1.8, velocity: 1)
                sleep(1)
            }
            capture("review-zoom-\(samplerID)")
        }
    }
}

/// Object icons (Task 17 part two): every SF Symbol the review may draw exists on this OS.
@MainActor
final class ObjectIconUITests: XCTestCase {
    func testEveryObjectSymbolExists() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"]
        app.launch()
        app.descendants(matching: .any).matching(identifier: "projects.settingsButton").firstMatch.tap()
        app.descendants(matching: .any).matching(identifier: "settings.diagnosticsLink").firstMatch.tap()
        let check = app.descendants(matching: .any).matching(identifier: "diagnostics.symbolCheck").firstMatch
        for _ in 0..<4 {
            guard !check.exists else { break }
            app.descendants(matching: .any).matching(identifier: "diagnostics.list").firstMatch.swipeUp()
        }
        XCTAssertTrue(check.waitUntilExists(timeout: 5))
        let text = ([check.label, (check.value as? String) ?? ""] + check.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
        XCTAssertTrue(text.contains("present"), text)
        XCTAssertFalse(text.contains("Missing"), text)
    }
}

/// The live AR view shares the marker entity with the review but cannot run in the simulator, so
/// this reads the DEBUG check of that entity tree: one true-scale model, no stem, no head.
@MainActor
final class SamplerMarkerTreeUITests: XCTestCase {
    func testKnownTypesAreOneTrueScaleModel() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"]
        app.launch()
        app.descendants(matching: .any).matching(identifier: "projects.settingsButton").firstMatch.tap()
        app.descendants(matching: .any).matching(identifier: "settings.diagnosticsLink").firstMatch.tap()
        let check = app.descendants(matching: .any).matching(identifier: "diagnostics.samplerMarkerCheck").firstMatch
        for _ in 0..<4 {
            guard !check.exists else { break }
            app.descendants(matching: .any).matching(identifier: "diagnostics.list").firstMatch.swipeUp()
        }
        XCTAssertTrue(check.waitUntilExists(timeout: 5))
        let text = ([check.label, (check.value as? String) ?? ""] + check.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
        XCTAssertTrue(text.contains("One true-scale model per known type"), text)
    }
}
