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

    /// The build in the notes with the most highlights, read from the notes file in the repository,
    /// so the test follows the notes instead of pinning a build.
    private func buildWithTheMostHighlights() throws -> (build: Int, count: Int) {
        let notes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json")
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: notes)) as? [[String: Any]])
        let counted = entries.compactMap { entry -> (Int, Int)? in
            guard let build = entry["build"] as? Int else { return nil }
            return (build, (entry["highlights"] as? [Any])?.count ?? 0)
        }
        let best = try XCTUnwrap(counted.max { $0.1 < $1.1 })
        return (best.0, best.1)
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

    /// B3: the build with the most highlights shows each of them, with its cropped picture.
    func testEveryHighlightOfABuildIsShown() throws {
        let (build, count) = try buildWithTheMostHighlights()
        let app = launch(build: String(build), seen: String(build - 1))
        XCTAssertTrue(element("whatsNew.title", in: app).waitForExistence(timeout: 10))
        for index in 0..<count {
            XCTAssertTrue(element("whatsNew.highlight.\(index)", in: app).exists, "highlight \(index)")
        }
        save("whats-new-pictures", of: app)
        let last = element("whatsNew.highlight.\(count - 1)", in: app)
        var swipes = 0
        while !last.isHittable && swipes < 6 { app.swipeUp(); swipes += 1 }
        save("whats-new-pictures-end", of: app)
    }

    func testNoCardOnAFirstInstall() {
        let app = launch(seen: nil)
        XCTAssertTrue(element("projects.list", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("whatsNew.title", in: app).waitForExistence(timeout: 2))
    }
}
