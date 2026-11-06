import UIKit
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
        XCTAssertTrue(element("whatsNew.title", in: app).waitUntilExists(timeout: 10))
        XCTAssertEqual(element("whatsNew.title", in: app).label, "What's New in PhotographAir")
        XCTAssertTrue(app.staticTexts["What's New in"].exists)
        XCTAssertTrue(app.staticTexts["PhotographAir"].exists)
        XCTAssertTrue(element("whatsNew.highlight.0", in: app).exists, "the newest build's first highlight")
        XCTAssertFalse(element("whatsNew.seeAll", in: app).exists, "the Release Notes page is cut (B4)")
        XCTAssertFalse(app.buttons["See all release notes"].exists)
        save("whats-new", of: app)
        element("whatsNew.continue", in: app).tap()
        XCTAssertTrue(element("projects.list", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("whatsNew.title", in: app).exists)
    }

    /// Task b85: with an old last seen build the card shows the rows of several builds, at most four,
    /// each with a symbol, and the Continue button stays on screen. The rows are counted from the first.
    func testRowsOfSeveralBuildsAreShownAtMostFour() {
        let app = launch(seen: "1")
        XCTAssertTrue(element("whatsNew.title", in: app).waitUntilExists(timeout: 10))
        XCTAssertTrue(element("whatsNew.highlight.0", in: app).exists)
        var count = 0
        while element("whatsNew.highlight.\(count)", in: app).exists { count += 1 }
        XCTAssertGreaterThan(count, 1, "more than the newest build's rows")
        XCTAssertLessThanOrEqual(count, 4, "at most four rows")
        XCTAssertTrue(element("whatsNew.continue", in: app).isHittable, "the button stays in view")
        save("whats-new-rows", of: app)
    }

    /// Every symbol named in the notes file exists in SF Symbols.
    func testEverySymbolInTheNotesExists() throws {
        let url = try XCTUnwrap(Bundle(for: WhatsNewUITests.self).url(forResource: "ReleaseNotes", withExtension: "json")
            ?? Bundle.allBundles.compactMap { $0.url(forResource: "ReleaseNotes", withExtension: "json") }.first
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("IndoorAirMapper/Resources/ReleaseNotes.json"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        var checked = 0
        for entry in entries {
            for highlight in (entry["highlights"] as? [[String: Any]]) ?? [] {
                let name = (highlight["symbol"] as? String) ?? "sparkles"
                XCTAssertNotNil(UIImage(systemName: name), "symbol \(name)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 0)
    }

    /// A first install has no last seen build. The simulator keeps the one an earlier run stored, so
    /// the test hands an empty one, which reads as none.
    func testNoCardOnAFirstInstall() {
        let app = launch(seen: "")
        XCTAssertTrue(element("projects.list", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("whatsNew.title", in: app).waitUntilExists(timeout: 2))
    }
}
