import XCTest

/// Task 39: a scan with small findings only looks like a scan that is fine. Going on is the
/// main button, nothing is asked, and what was found is one plain line each under "More".
/// Screenshots go to CALM_SCAN_SCREENSHOT_DIR when it is set (TEST_RUNNER_ in front of it on
/// the command line), and are always attached.
final class ScanCompleteSmallFindingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["CALM_SCAN_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    func testAScanWithSmallFindingsLooksLikeAScanThatIsFine() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-scanCompleteHarness", "-scanCompleteSmallFindings"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("scan.completeTitle", in: app).label, "Room scan complete")
        XCTAssertTrue(element("scan.placeNowNote", in: app).exists)

        // The first view: no message of the check, no warning, and nothing that asks.
        for identifier in ["scan.alignmentWarning", "scan.completeWarning", "scan.choiceError", "scan.note"] {
            XCTAssertFalse(element(identifier, in: app).exists, identifier)
        }
        XCTAssertTrue(element("scan.continueButton", in: app).exists, "The main button goes on")
        XCTAssertFalse(element("scan.continueAnywayButton", in: app).exists, "Nothing is asked")
        XCTAssertFalse(element("scan.scanAgainButton", in: app).exists, "Scan Again is not on the first view")
        let firstView = app.staticTexts.allElementsBoundByIndex.map(\.label) + app.buttons.allElementsBoundByIndex.map(\.label)
        for text in firstView {
            for word in ["warning", "problem", "error", "suspect", "scan again", "rescan", "anyway"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
        // The main button is the first of the buttons of the screen, above "Done".
        let goOn = element("scan.continueButton", in: app).frame
        let done = element("scan.completeCloseButton", in: app).frame
        XCTAssertLessThan(goOn.minY, done.minY)
        save("small-findings-portrait-first-view")

        // "More" holds one line for each finding, and "Scan Again".
        element("scan.moreNotices", in: app).tap()
        let notes = app.descendants(matching: .any).matching(identifier: "scan.note")
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 5))
        let lines = notes.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(lines.count, 2, "\(lines)")
        XCTAssertTrue(lines.contains("One wall could not be read well. It may have glass, slats, or things in front of it. It does not change the result."), "\(lines)")
        XCTAssertTrue(
            lines.contains("The app could not read the height of the floor well. Heights above the floor come from the room model."),
            "\(lines)"
        )
        XCTAssertTrue(element("scan.scanAgainButton", in: app).exists)
        save("small-findings-portrait-more")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(element("scan.continueButton", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("scan.continueButton", in: app).isHittable)
        save("small-findings-landscape-more")
        element("scan.moreNotices", in: app).tap()
        XCTAssertFalse(element("scan.note", in: app).exists)
        save("small-findings-landscape-first-view")
    }

    func testASeriousFindingStillSaysWhatToDoFirst() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-scanCompleteHarness"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitForExistence(timeout: 10))
        // Task 39, point 8: the screen does not say two things. No "complete" and no invitation
        // to place next to the advice to scan again.
        XCTAssertEqual(element("scan.completeTitle", in: app).label, "Room scanned")
        XCTAssertFalse(element("scan.placeNowNote", in: app).exists)
        XCTAssertTrue(element("scan.alignmentWarning", in: app).exists)
        XCTAssertTrue(element("scan.scanAgainButton", in: app).exists)
        XCTAssertTrue(element("scan.continueAnywayButton", in: app).exists)
        let scanAgain = element("scan.scanAgainButton", in: app).frame
        let anyway = element("scan.continueAnywayButton", in: app).frame
        XCTAssertLessThan(scanAgain.minY, anyway.minY, "Scan Again is the main button")
        save("serious-finding-portrait-2")
    }
}
