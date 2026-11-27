import XCTest

/// Task 115: taps again and again on one spot of the camera view where no outline is bring up the outline of the
/// candidate the scan keeps hidden there; one more tap keeps it as any outline. The simulator cannot scan, so the
/// overlay harness has one made-up hidden candidate (top right, its middle at 70 and 14 percent of the screen) and runs
/// the real rule on it.
@MainActor
final class ScanVentTapBringUpUITests: XCTestCase {
    private let hiddenID = "B3D13A10-0000-4000-8000-000000000115"
    private let sureID = "B3D13A10-0000-4000-8000-000000000058"

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["T115_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scanOverlayHarness"]
        app.launch()
        XCTAssertTrue(element("ventBadge.dismiss.\(sureID)", in: app).waitUntilExists(timeout: 15), "the harness didn't show")
        return app
    }

    func testTwoTapsOnAHiddenCandidateBringUpItsOutlineAndOneMoreTapKeepsIt() {
        let app = launch()
        let outline = element("ventHighlight.\(hiddenID)", in: app)
        XCTAssertFalse(outline.exists, "hidden at first")
        let spot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.14))

        spot.tap()
        XCTAssertFalse(outline.exists, "one tap brings up nothing")
        spot.tap()
        XCTAssertTrue(outline.waitUntilExists(timeout: 5), "two taps on its spot bring up its outline")
        XCTAssertEqual(element("harness.tapReadout", in: app).label, "broughtUp=1 nothingThere=0")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=0 dismissed=0 shown=3")
        XCTAssertTrue(element("ventBadge.dismiss.\(hiddenID)", in: app).exists, "its X, as on any outline")
        save("t115-brought-up")

        // One more tap keeps it as any outline: the mark, its check and the small chooser.
        outline.tap()
        XCTAssertTrue(element("ventBadge.check.\(hiddenID)", in: app).waitUntilExists(timeout: 5), "no check on the kept outline")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=3")
        XCTAssertTrue(element("harness.chooserReadout", in: app).label.hasPrefix("chooser=open"), "the chooser opens as for any outline")
        save("t115-kept")
    }

    /// Review of task 115, M1: the owner taps "a bunch". Every quick tap after the one that kept it keeps it; the check
    /// still takes the mark back.
    func testMoreQuickTapsOnTheBroughtUpOutlineKeepItAndTheCheckTakesItBack() {
        let app = launch()
        let outline = element("ventHighlight.\(hiddenID)", in: app)
        let spot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.14))
        spot.tap()
        spot.tap()
        XCTAssertTrue(outline.waitUntilExists(timeout: 5), "two taps bring up its outline")
        // Taps 3, 4 and 5 on the same spot, now on its outline.
        spot.tap()
        spot.tap()
        spot.tap()
        let check = element("ventBadge.check.\(hiddenID)", in: app)
        XCTAssertTrue(check.waitUntilExists(timeout: 5), "still kept after five taps")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=3")
        // Review 2, finding 2: while the taps are quick its badge waits; once they stop, the check works as before.
        let quiet = element("harness.quietReadout", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "quiet=0"), on: quiet, timeout: 8), quiet.label)
        check.tap()
        XCTAssertTrue(element("ventBadge.dismiss.\(hiddenID)", in: app).waitUntilExists(timeout: 5), "the check takes the mark back")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=0 dismissed=0 shown=3")
    }

    /// Review 2, finding 2: a quick tap on the badge's spot right after the outline came up keeps the vent; it never
    /// dismisses it.
    func testAQuickTapOnTheBadgeOfAJustBroughtUpOutlineKeepsIt() {
        let app = launch()
        let spot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.14))
        spot.tap()
        spot.tap()
        let x = element("ventBadge.dismiss.\(hiddenID)", in: app)
        XCTAssertTrue(x.waitUntilExists(timeout: 5), "two taps bring up its outline with its X")
        x.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("ventBadge.check.\(hiddenID)", in: app).waitUntilExists(timeout: 5), "kept, not dismissed")
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=3")
    }

    func testRepeatedTapsWhereNothingIsChangeNothing() {
        let app = launch()
        let empty = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.75))
        empty.tap()
        empty.tap()
        let tapReadout = element("harness.tapReadout", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "broughtUp=0 nothingThere=1"), on: tapReadout, timeout: 5), tapReadout.label)
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=0 dismissed=0 shown=2", "nothing new is drawn or kept")
        XCTAssertFalse(element("ventHighlight.\(hiddenID)", in: app).exists)
    }

    func testASingleTapOnAnOutlineStillKeepsIt() {
        let app = launch()
        element("ventHighlight.\(sureID)", in: app).tap()
        XCTAssertTrue(element("ventBadge.check.\(sureID)", in: app).waitUntilExists(timeout: 5))
        XCTAssertEqual(element("harness.readout", in: app).label, "marked=1 dismissed=0 shown=2")
        XCTAssertEqual(element("harness.tapReadout", in: app).label, "broughtUp=0 nothingThere=0", "a tap on an outline isn't a tap where no outline is")
    }
}
