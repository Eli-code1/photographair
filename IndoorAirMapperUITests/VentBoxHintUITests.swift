import XCTest

/// Task b107, ruling 1: the first box of a scan on this iPad gets a small callout with an arrow,
/// "Boxes show possible vents. Tap one if it's a vent." It never covers the box or its X, goes
/// with a tap on any box or after 8 seconds on the screen, and never shows again once seen. The simulator cannot
/// scan, so the boxes come from the overlay harness (`-scanOverlayHarness`); `-resetVentBoxHint`
/// forgets that it was seen. Pictures go to B107_SCREENSHOT_DIR when it is set.
@MainActor
final class VentBoxHintUITests: XCTestCase {
    private let sureID = "B3D13A10-0000-4000-8000-000000000058"
    private let likelyID = "B3D13A10-0000-4000-8000-000000000059"
    private let text = "Boxes show possible vents. Tap one if it's a vent."

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["B107_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    /// `reset`: forget that the hint was seen. Otherwise the harness reads the stored flag
    /// (`-ventBoxHintStored`); without either the harness has no hint, as every other test sees it.
    private func launch(reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scanOverlayHarness"] + (reset ? ["-resetVentBoxHint"] : ["-ventBoxHintStored"])
        app.launch()
        XCTAssertTrue(element("ventHighlight.\(sureID)", in: app).waitUntilExists(timeout: 15), "no box")
        return app
    }

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    func testTheFirstBoxSaysWhatTheBoxesAreUntilABoxIsTapped() {
        let app = launch(reset: true)
        let hint = element("scan.ventBoxHint", in: app)
        XCTAssertTrue(hint.waitUntilExists(timeout: 5), "no hint beside the first box")
        XCTAssertEqual(hint.label, text)
        let box = element("ventHighlight.\(sureID)", in: app)
        let x = element("ventBadge.dismiss.\(sureID)", in: app)
        XCTAssertFalse(hint.frame.intersects(box.frame), "over the box: \(hint.frame) \(box.frame)")
        XCTAssertFalse(hint.frame.intersects(x.frame), "over its X: \(hint.frame) \(x.frame)")
        XCTAssertFalse(hint.frame.intersects(element("ventHighlight.\(likelyID)", in: app).frame), "over the other box")
        XCTAssertTrue(app.frame.contains(hint.frame), "off the screen")
        save("b107-first-box-hint-\(device)", app)

        // A tap on the box ends it; the tap still marks the box.
        box.tap()
        hint.assertCloses("the hint goes with a tap on a box", staysGoneFor: 1)
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=2")
        save("b107-first-box-hint-after-tap-\(device)", app)

        // Never again on this iPad.
        app.terminate()
        let again = launch(reset: false)
        XCTAssertFalse(element("scan.ventBoxHint", in: again).waitUntilExists(timeout: 3), "shown a second time")
    }

    func testTheXOfABoxEndsTheHintToo() {
        let app = launch(reset: true)
        let hint = element("scan.ventBoxHint", in: app)
        XCTAssertTrue(hint.waitUntilExists(timeout: 5))
        element("ventBadge.dismiss.\(likelyID)", in: app).tap()
        hint.assertCloses("the hint goes with the X of any box", staysGoneFor: 1)
    }

    func testOtherTestsOfTheHarnessNeverSeeTheHint() {
        let app = XCUIApplication()
        app.launchArguments = ["-scanOverlayHarness"]
        app.launch()
        XCTAssertTrue(element("ventHighlight.\(sureID)", in: app).waitUntilExists(timeout: 15))
        XCTAssertFalse(element("scan.ventBoxHint", in: app).waitUntilExists(timeout: 3), "the harness shows it only when a test asks")
    }

    func testTheHintGoesByItselfAfterEightSecondsOnTheScreen() {
        let app = launch(reset: true)
        let hint = element("scan.ventBoxHint", in: app)
        XCTAssertTrue(hint.waitUntilExists(timeout: 5))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: hint, timeout: 14), "still there after 14 seconds")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=0 dismissed=0 shown=2", "nothing was tapped")
        app.terminate()
        let again = launch(reset: false)
        XCTAssertFalse(element("scan.ventBoxHint", in: again).waitUntilExists(timeout: 3), "shown a second time")
    }
}
