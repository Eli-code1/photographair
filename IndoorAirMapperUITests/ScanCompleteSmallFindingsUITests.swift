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

    /// Build 78: a weak map gets one line on the completion screen, and Later stays.
    func testAWeakMapAsksForALookAndLaterStays() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness", "-scanCompleteWeakMap"]
        app.launch()
        let line = element("scan.weakMapLine", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10))
        XCTAssertEqual(line.label, "Look around the room for a moment so the iPad can find it again later.")
        XCTAssertEqual(element("scan.completeCloseButton", in: app).label, "Later")
        XCTAssertTrue(element("scan.completeCloseButton", in: app).isEnabled)
        save("scan-complete-weak-map")
    }

    /// A scan without a weak map has no line about it (a test of its own until build 83, on the same
    /// launch), and a scan with small findings looks like a scan that is fine.
    func testAScanWithSmallFindingsLooksLikeAScanThatIsFineWithNoWeakMapLine() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness", "-scanCompleteSmallFindings"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("scan.weakMapLine", in: app).exists, "no weak map: no line")
        XCTAssertEqual(element("scan.completeTitle", in: app).label, "Room Scanned")
        // Design batch B: the big button, "Later"; no invitation line. Task b85: no spinner line
        // for the vent search (the candidates are listed instead, and this harness has none).
        XCTAssertFalse(element("scan.lookingForVents", in: app).exists)
        XCTAssertFalse(element("scan.placeNowNote", in: app).exists)
        XCTAssertEqual(element("scan.continueButton", in: app).label, "Place Samplers and Vents")
        XCTAssertEqual(element("scan.completeCloseButton", in: app).label, "Later")
        XCTAssertEqual(element("scan.moreNotices", in: app).label, "2 notes")

        // The first view: no message of the check, no warning, and nothing that asks.
        for identifier in ["scan.alignmentWarning", "scan.completeWarning", "scan.choiceError", "scan.note"] {
            XCTAssertFalse(element(identifier, in: app).exists, identifier)
        }
        XCTAssertTrue(element("scan.continueButton", in: app).exists, "The main button goes on")
        XCTAssertFalse(element("scan.continueAnywayButton", in: app).exists, "Nothing is asked")
        XCTAssertFalse(element("scan.scanAgainButton", in: app).exists, "Scan Again is not on the first view")
        XCTAssertFalse(app.buttons["More"].exists, "design batch B: the More control goes")
        let firstView = app.staticTexts.allElementsBoundByIndex.map(\.label) + app.buttons.allElementsBoundByIndex.map(\.label)
        for gone in ["Room geometry captured.", "Searching for possible HVAC features...", "Place samplers and vents now", "Looking for vents"] {
            XCTAssertFalse(firstView.contains { $0.hasPrefix(gone) }, gone)
        }
        for text in firstView {
            for word in ["warning", "problem", "error", "suspect", "scan again", "rescan", "anyway"] {
                XCTAssertFalse(text.lowercased().contains(word), "\"\(word)\" in: \(text)")
            }
        }
        // The main button is the first of the buttons of the screen, above "Later".
        let goOn = element("scan.continueButton", in: app).frame
        let done = element("scan.completeCloseButton", in: app).frame
        XCTAssertLessThan(goOn.minY, done.minY)
        save("small-findings-portrait-first-view")

        // "2 notes" holds one line for each finding, and "Scan Again". It is left aligned with
        // its lines (the owner: "The more thing is weirdly aligne").
        element("scan.moreNotices", in: app).tap()
        let notes = app.descendants(matching: .any).matching(identifier: "scan.note")
        XCTAssertTrue(notes.firstMatch.waitUntilExists(timeout: 5))
        let lines = notes.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(lines.count, 2, "\(lines)")
        XCTAssertTrue(lines.contains("One wall couldn't be read well (glass, slats, or things in front of it, probably). It doesn't change the result."), "\(lines)")
        XCTAssertTrue(
            lines.contains("The floor height couldn't be read well, so heights above the floor come from the room model."),
            "\(lines)"
        )
        XCTAssertTrue(element("scan.scanAgainButton", in: app).exists)
        let fold = element("scan.moreNotices", in: app).frame
        let firstNote = notes.firstMatch.frame
        XCTAssertEqual(fold.minX, firstNote.minX, accuracy: 2, "the fold starts where its lines start")
        save("small-findings-portrait-more")

        XCUIDevice.shared.orientation = .landscapeLeft
        // The turn takes a moment under load: go on once the window is wider than it is high,
        // so the tap below does not land mid-turn (build 88 gate, 2026-11-17).
        let window = app.windows.firstMatch
        for _ in 0..<20 where window.frame.width <= window.frame.height {
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the turn ends")], timeout: 0.5)
        }
        XCTAssertGreaterThan(window.frame.width, window.frame.height, "the iPad turned")
        XCTAssertTrue(element("scan.continueButton", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("scan.continueButton", in: app).isHittable)
        save("small-findings-landscape-more")
        element("scan.moreNotices", in: app).tap()
        XCTAssertTrue(element("scan.note", in: app).waitUntilGone(timeout: 5), "the notes close")
        save("small-findings-landscape-first-view")
    }

    func testASeriousFindingStillSaysWhatToDoFirst() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 10))
        // Task 39, point 8: the screen does not say two things: no green check mark next to
        // the advice to scan again. Design batch B: the title is "Room Scanned" for every scan.
        XCTAssertEqual(element("scan.completeTitle", in: app).label, "Room Scanned")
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
