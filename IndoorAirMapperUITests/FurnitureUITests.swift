import XCTest

/// Drawn furniture (Task 17): the DEBUG furniture preview for every category, the build timing,
/// and the demo room review. Screenshots go to FURNITURE_SCREENSHOT_DIR when it is set.
@MainActor
final class FurnitureUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private var directory: String? { ProcessInfo.processInfo.environment["FURNITURE_SCREENSHOT_DIR"] }

    /// A pause that only lets a freshly made RealityView draw before its picture. A run without
    /// FURNITURE_SCREENSHOT_DIR (the full suite) checks the same things and skips it.
    private func pauseForThePicture(_ seconds: UInt32) {
        if directory != nil { sleep(seconds) }
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func launch(seedDemo: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-uiTestingShowsDeveloper"] + (seedDemo ? ["-seedDemoProject"] : [])
        app.launch()
        return app
    }

    func testFurniturePreviewEveryCategoryAndTiming() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        element("settings.diagnosticsLink", in: app).tap()
        let link = element("diagnostics.furniturePreviewLink", in: app)
        for _ in 0..<8 {
            guard !(link.exists && link.isHittable) else { break }
            element("diagnostics.list", in: app).swipeUp()
        }
        XCTAssertTrue(link.waitUntilExists(timeout: 5))
        link.tap()
        XCTAssertTrue(element("furniturePreview.stage", in: app).waitUntilExists(timeout: 10))
        pauseForThePicture(2)
        capture("furniture-all")

        element("furniturePreview.measure", in: app).tap()
        let timing = element("furniturePreview.timing", in: app)
        XCTAssertTrue(timing.label.contains("60 objects"), timing.label)
        if let directory {
            try? timing.label.write(toFile: directory + "/furniture-timing.txt", atomically: true, encoding: .utf8)
        }

        let categories = ["storage", "refrigerator", "stove", "bed", "sink", "washerDryer", "toilet", "bathtub",
                          "oven", "dishwasher", "table", "sofa", "chair", "fireplace", "television", "stairs", "object"]
        for category in categories {
            element("furniturePreview.category", in: app).tap()
            let option = app.buttons[category].firstMatch
            // Design D: the menu holds 18 choices and is taller than the room under the picker, so
            // the lower ones ("oven" and on) are scrolled to inside the menu, from a visible choice.
            for _ in 0..<4 {
                guard !(option.exists && option.isHittable) else { break }
                let visible = (["All"] + categories).map { app.buttons[$0].firstMatch }.last { $0.exists && $0.isHittable }
                visible?.swipeUp(velocity: .slow)
            }
            XCTAssertTrue(option.waitUntilExists(timeout: 5), category)
            option.tap()
            // A freshly created RealityView takes a moment to draw its first frame.
            pauseForThePicture(3)
            capture("furniture-\(category)")
        }
    }

    func testDemoRoomShowsDrawnFurniture() {
        let app = launch(seedDemo: true)
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        // Task b85: the Room tab has no Objects key any more; the scene's DEBUG value says the
        // demo room's furniture is drawn.
        let drawn = element("review.debug.drawnObjects", in: app)
        XCTAssertTrue(drawn.waitUntilExists(timeout: 5))
        for name in ["Table", "Storage"] {
            XCTAssertTrue(((drawn.value as? String) ?? "").contains(name), "\(name) is drawn: \(drawn.value ?? "")")
        }
        pauseForThePicture(2)
        capture("demo-room-perspective")
        element("review.view.top", in: app).tap()
        pauseForThePicture(2)
        capture("demo-room-top")
    }
}
