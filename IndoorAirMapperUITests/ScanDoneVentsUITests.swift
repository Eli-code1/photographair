import XCTest

/// Task b85, rulings 2 to 4: the scan-finished screen (the green check) keeps the vent confirmed
/// during the scan without asking, lists the other candidates with the Possible Vents rows instead of
/// a "Looking for vents" spinner, and keeps "Place Samplers and Vents" as its big button with
/// "Later" under it. The simulator cannot scan, so the harness shows the screen for the seeded
/// test room (`-scanCompleteCandidates`). Pictures go to B85_SCREENSHOT_DIR when it is set.
@MainActor
final class ScanDoneVentsUITests: XCTestCase {
    private let markedID = "B3D13A10-0000-4000-8000-000000000050"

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
        guard let directory = ProcessInfo.processInfo.environment["B85_SCREENSHOT_DIR"] ?? ProcessInfo.processInfo.environment["B107_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness", "-scanCompleteCandidates", "-seedHVACCandidates"] + arguments
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 15))
        return app
    }

    /// Opens "Others (N)" when the rows the app is unsure of are folded, so every row can be seen.
    private func openOthers(_ app: XCUIApplication) {
        let others = element("scan.vents.others", in: app)
        if others.exists { others.tap() }
    }

    /// Scrolls so `item` sits near the top of the screen (`atHeight` of the screen down), slowly, so
    /// the list does not glide on. Where everything fits, the screen springs back and stays put.
    private func bring(_ item: XCUIElement, toHeight atHeight: CGFloat, _ app: XCUIApplication) {
        let start = item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: atHeight))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Task b113: pictures of the vents section (the kept count, the Possible Vents rows, the opener for
    /// the others), closed and open, in light, in dark and with large text, to compare the look.
    func testPicturesOfTheVentsSection() {
        addTeardownBlock { XCUIDevice.shared.appearance = .light }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let looks: [(name: String, appearance: XCUIDevice.Appearance, largeText: Bool)] = [
            ("light", .light, false), ("dark", .dark, false), ("large-text", .light, true)
        ]
        for look in looks {
            XCUIDevice.shared.appearance = look.appearance
            let largeText = look.largeText ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] : []
            // One vent kept, one possible vent, and one rejected before, so the opener for the others shows.
            let app = launch(["-seedScanMark", "-seedRejectedCandidate"] + largeText)
            let kept = element("scan.ventsKept", in: app)
            XCTAssertTrue(kept.waitUntilExists(timeout: 10), "no Vents Kept row")
            XCTAssertTrue(element("scan.vents", in: app).waitUntilExists(timeout: 10), "no Possible Vents")
            let others = element("scan.vents.others", in: app)
            XCTAssertTrue(others.waitUntilExists(timeout: 10), "no opener for the others")
            bring(kept, toHeight: 0.1, app)
            save("vents-section-\(device)-\(look.name)-1-closed", app)
            openOthers(app)
            XCTAssertTrue(app.buttons["Bring Back"].waitUntilExists(timeout: 5), "the others did not open")
            bring(others, toHeight: 0.25, app)
            save("vents-section-\(device)-\(look.name)-2-open", app)
            app.terminate()
        }
    }

    func testTheMarkedVentIsKeptAndTheOthersAreOfferedUnderTheGreenCheck() {
        let app = launch(["-seedScanMark"])
        let vents = element("scan.vents", in: app)
        XCTAssertTrue(vents.waitUntilExists(timeout: 10), "the other candidates are not offered")
        XCTAssertEqual(vents.label, "Possible Vents (2)", "the marked one is kept, not asked")
        // Task b107, ruling 2: the kept one is counted above the list, so its count is not read as the vents found.
        let kept = element("scan.ventsKept", in: app)
        XCTAssertTrue(kept.waitUntilExists(timeout: 10), "no Vents Kept row")
        XCTAssertEqual(kept.label, "Vents Kept")
        XCTAssertEqual(element("scan.ventsKept.value", in: app).label, "1")
        XCTAssertLessThan(kept.frame.maxY, vents.frame.minY, "above the list")
        XCTAssertFalse(element("scan.lookingForVents", in: app).exists, "no spinner line")
        XCTAssertFalse(app.staticTexts["Marked during the scan (1)"].exists, "no group that asks")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier CONTAINS '.answer.'")).firstMatch.exists, "no air question on this screen")
        XCTAssertFalse(app.buttons["hvacReview.confirm.\(markedID)"].exists, "the marked vent has no row")
        openOthers(app)
        let vent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.confirm.'")).firstMatch
        XCTAssertTrue(vent.waitUntilExists(timeout: 5))
        XCTAssertEqual(vent.label, "Vent")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.reject.'")).firstMatch.label, "Not a Vent")
        XCTAssertTrue(app.buttons["Show in Room"].exists)
        // Owner's rule: nothing says how a vent was chosen.
        // Task b107: "Possible Vents" is the list's own name, not a level of one row, so it is left out here.
        let texts = app.staticTexts.allElementsBoundByIndex.map { $0.label.replacingOccurrences(of: "Possible Vents", with: "") }
        for word in ["Likely", "Possible", "Unlikely", "score", "detector", "points", "look"] {
            XCTAssertFalse(texts.contains { $0.localizedCaseInsensitiveContains(word) }, "\(word) on the screen: \(texts)")
        }
        // Ruling 4: Place stays the big button, under the rows, with Later under it.
        let place = element("scan.continueButton", in: app)
        let later = element("scan.completeCloseButton", in: app)
        XCTAssertEqual(place.label, "Place Samplers and Vents")
        XCTAssertEqual(later.label, "Later")
        XCTAssertTrue(place.isEnabled, "Place does not wait for the list")
        XCTAssertLessThan(vents.frame.minY, place.frame.minY)
        XCTAssertLessThan(place.frame.minY, later.frame.minY)
        app.swipeDown()
        save("b85-scan-done-with-candidates", app)
        app.swipeUp()
        save("b85-scan-done-with-candidates-bottom", app)

        // An answer here: Not a Vent takes the row away, as on the Possible Vents list.
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.reject.'")).firstMatch.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Possible Vents (1)'"), on: vents, timeout: 10), vents.label)
        save("b85-scan-done-after-not-a-vent", app)
    }

    func testVentOpensTheSameQuestionAsTheVentsFoundList() {
        let app = launch([])
        let vents = element("scan.vents", in: app)
        XCTAssertTrue(vents.waitUntilExists(timeout: 10))
        XCTAssertEqual(vents.label, "Possible Vents (3)", "nothing was marked: every candidate is offered")
        XCTAssertFalse(element("scan.ventsKept", in: app).exists, "no Vents Kept row at zero")
        openOthers(app)
        let vent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hvacReview.confirm.'")).firstMatch
        XCTAssertTrue(vent.waitUntilExists(timeout: 5))
        vent.tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 10))
        element("hvacConfirm.answer.airGoesIn", in: app).tap()
        element("hvacConfirm.saveButton", in: app).tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Possible Vents (2)'"), on: vents, timeout: 10), vents.label)
        // Task b107, fix round 1: a vent saved with Vent here counts as kept too, right away.
        let kept = element("scan.ventsKept.value", in: app)
        XCTAssertTrue(kept.waitUntilExists(timeout: 10), "the saved vent isn't counted as kept")
        XCTAssertEqual(kept.label, "1")
    }

    func testAScanWithNoCandidatesSaysNothingAboutVents() {
        // A screen with no candidates to offer says nothing about vents at all.
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness", "-scanCompleteSmallFindings"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 15))
        XCTAssertFalse(element("scan.vents", in: app).exists)
        XCTAssertFalse(element("scan.lookingForVents", in: app).exists)
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(texts.contains { $0.localizedCaseInsensitiveContains("possible vents") || $0.localizedCaseInsensitiveContains("vents found") || $0.localizedCaseInsensitiveContains("no vents") }, "\(texts)")
        XCTAssertFalse(element("scan.ventsKept", in: app).exists)
    }
}
