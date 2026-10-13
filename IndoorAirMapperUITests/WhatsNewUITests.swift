import XCTest

/// Task 70: the "What's new" card on the projects screen. The launch arguments pretend that build 61 was
/// the last one seen and that build 62 is running (the build with three highlights). Design batch E: no
/// link to a Release Notes page, pictures cropped to the control that changed. The screenshot also goes
/// to WHATS_NEW_SCREENSHOT_DIR and DESIGN_E_SCREENSHOT_DIR when set.
@MainActor
final class WhatsNewUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(seen: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-uiTestingCurrentBuild", "62"]
        if let seen { app.launchArguments += ["-releaseNotes.lastSeenBuild", seen] }
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func testTheCardShowsTheHighlightsAndContinueClosesIt() {
        let app = launch(seen: "61")
        XCTAssertTrue(element("whatsNew.title", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["What's new in PhotographAir"].exists)
        XCTAssertTrue(app.staticTexts["Scan first"].exists)
        XCTAssertTrue(element("whatsNew.highlight.2", in: app).exists)
        XCTAssertFalse(element("whatsNew.seeAll", in: app).exists, "the Release Notes page is cut (B4)")
        XCTAssertFalse(app.buttons["See all release notes"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "whats-new"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["WHATS_NEW_SCREENSHOT_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("whats-new.png"))
        }
        if let directory = ProcessInfo.processInfo.environment["DESIGN_E_SCREENSHOT_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("whats-new.png"))
        }
        element("whatsNew.continue", in: app).tap()
        XCTAssertTrue(element("projects.list", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("whatsNew.title", in: app).exists)
    }

    func testNoCardOnAFirstInstall() {
        let app = launch(seen: nil)
        XCTAssertTrue(element("projects.list", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("whatsNew.title", in: app).waitForExistence(timeout: 2))
    }
}
