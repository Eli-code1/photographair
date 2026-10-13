import XCTest

/// Task 70: the "What's new" card on the projects screen. Nothing is pinned to a build number: the
/// launch argument `-uiTestingCurrentBuild newest` makes the app pretend the build of the newest notes
/// entry, and a last seen build of 1 makes that build new. The highlights are found by their
/// accessibility identifiers, not by their titles. Design batch E: no link to a Release Notes page
/// (B4, L10), and the pictures are cropped to the control that changed (B3). The screenshots also go
/// to WHATS_NEW_SCREENSHOT_DIR and DESIGN_E_SCREENSHOT_DIR when set.
@MainActor
final class WhatsNewUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(build: String = "newest", seen: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-uiTestingCurrentBuild", build]
        if let seen { app.launchArguments += ["-releaseNotes.lastSeenBuild", seen] }
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, of app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        for key in ["WHATS_NEW_SCREENSHOT_DIR", "DESIGN_E_SCREENSHOT_DIR"] {
            if let directory = ProcessInfo.processInfo.environment[key] {
                try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
            }
        }
    }

    func testTheCardShowsTheHighlightsAndContinueClosesIt() {
        let app = launch(seen: "1")
        XCTAssertTrue(element("whatsNew.title", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["What's new in PhotographAir"].exists)
        XCTAssertTrue(element("whatsNew.highlight.0", in: app).exists, "the newest build's first highlight")
        XCTAssertFalse(element("whatsNew.seeAll", in: app).exists, "the Release Notes page is cut (B4)")
        XCTAssertFalse(app.buttons["See all release notes"].exists)
        save("whats-new", of: app)
        element("whatsNew.continue", in: app).tap()
        XCTAssertTrue(element("projects.list", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("whatsNew.title", in: app).exists)
    }

    /// B3: the build with the most highlights (`-uiTestingCurrentBuild mostHighlights`) shows each of
    /// them with its cropped picture. The highlights are counted on screen, from the first one on.
    func testEveryHighlightOfABuildIsShown() {
        let app = launch(build: "mostHighlights", seen: "1")
        XCTAssertTrue(element("whatsNew.title", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("whatsNew.highlight.0", in: app).exists)
        var count = 0
        while element("whatsNew.highlight.\(count)", in: app).exists { count += 1 }
        XCTAssertGreaterThan(count, 1, "the build with the most highlights has more than one")
        XCTAssertLessThanOrEqual(count, 3, "up to three highlights")
        save("whats-new-pictures", of: app)
        let last = element("whatsNew.highlight.\(count - 1)", in: app)
        var swipes = 0
        while !last.isHittable && swipes < 6 { app.swipeUp(); swipes += 1 }
        save("whats-new-pictures-end", of: app)
    }

    /// A first install has no last seen build. The simulator keeps the one an earlier run stored, so
    /// the test hands an empty one, which reads as none.
    func testNoCardOnAFirstInstall() {
        let app = launch(seen: "")
        XCTAssertTrue(element("projects.list", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("whatsNew.title", in: app).waitForExistence(timeout: 2))
    }
}
