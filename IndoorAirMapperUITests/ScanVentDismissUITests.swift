import XCTest

/// Task 58: the badge on each outline during the scan (an X, or a check once marked), and the
/// folded group of what was dismissed in the list after the scan. The simulator cannot scan, so
/// the outlines come from the overlay harness and the list from the seeded test room.
@MainActor
final class ScanVentDismissUITests: XCTestCase {
    private let sureID = "B3D13A10-0000-4000-8000-000000000058"
    private let likelyID = "B3D13A10-0000-4000-8000-000000000059"

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        guard let directory = ProcessInfo.processInfo.environment["T58_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func readout(_ app: XCUIApplication) -> String { element("harness.readout", in: app).label }

    func testEachOutlineHasAnXUntilItIsMarkedThenACheck() {
        let app = XCUIApplication()
        app.launchArguments = ["-scanOverlayHarness"]
        app.launch()
        let sureX = element("ventBadge.dismiss.\(sureID)", in: app)
        let likelyX = element("ventBadge.dismiss.\(likelyID)", in: app)
        XCTAssertTrue(sureX.waitForExistence(timeout: 15), "no X on the sure outline")
        XCTAssertTrue(likelyX.exists, "no X on the likely outline")
        XCTAssertEqual(sureX.label, "Not a vent")
        XCTAssertGreaterThanOrEqual(sureX.frame.width, 43, "the hit area is 44 points")
        XCTAssertFalse(element("ventBadge.check.\(sureID)", in: app).exists, "one badge each")
        save("t58-outline-x")

        // A tap inside the outline marks it: the X gives way to a check.
        element("ventHighlight.\(sureID)", in: app).tap()
        let check = element("ventBadge.check.\(sureID)", in: app)
        XCTAssertTrue(check.waitForExistence(timeout: 5), "no check on the marked outline")
        XCTAssertFalse(sureX.exists, "one badge each")
        XCTAssertEqual(readout(app), "marked=1 dismissed=0 shown=2")
        save("t58-marked-check")

        // The check takes the mark back.
        check.tap()
        XCTAssertTrue(sureX.waitForExistence(timeout: 5))
        XCTAssertEqual(readout(app), "marked=0 dismissed=0 shown=2")

        // The X dismisses the outline.
        likelyX.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("ventHighlight.\(likelyID)", in: app))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "the dismissed outline is still drawn")
        XCTAssertEqual(readout(app), "marked=0 dismissed=1 shown=1")
    }

    func testTheListFoldsWhatWasDismissedAndBringBackOffersItAgain() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-seedDismissedCandidate"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        let candidatesButton = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidatesButton.waitForExistence(timeout: 5))
        candidatesButton.tap()
        XCTAssertTrue(app.staticTexts["Possible features detected: 3"].waitForExistence(timeout: 10), "a dismissed one is not counted")

        let title = app.staticTexts["Dismissed during the scan (1)"]
        for _ in 0..<6 where !(title.exists && title.isHittable) { app.swipeUp() }
        XCTAssertTrue(title.exists, "no folded group")
        let bringBack = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.bringBackDismissed.'")).firstMatch
        XCTAssertFalse(bringBack.exists, "the group is closed at first")
        app.buttons["Dismissed during the scan (1)"].tap()
        if !bringBack.waitForExistence(timeout: 5) { save("t58-debug-group") }
        XCTAssertTrue(bringBack.exists, "the group did not open: \(app.debugDescription)")
        for _ in 0..<4 where !bringBack.isHittable { app.swipeUp() }
        save("t58-list-dismissed-open")

        bringBack.tap()
        let groupGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [groupGone], timeout: 10), .completed, "the group did not shrink away")
        for _ in 0..<6 where !app.staticTexts["Possible features detected: 4"].exists { app.swipeDown() }
        XCTAssertTrue(app.staticTexts["Possible features detected: 4"].waitForExistence(timeout: 5), "not offered again")
    }
}
