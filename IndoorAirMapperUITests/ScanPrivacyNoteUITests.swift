import XCTest

/// The note to keep people and what has someone's information out of the pictures, on the screens
/// that save pictures. The harnesses stand in for the scan, since the simulator cannot run RoomPlan.
@MainActor
final class ScanPrivacyNoteUITests: XCTestCase {
    private let note = "Keep people out of view, and anything with someone's information, like papers, screens and badges: the iPad saves pictures as you scan."

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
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
        if let directory = ProcessInfo.processInfo.environment["SCAN_PRIVACY_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// Turns the iPad and waits for the turn to finish: a frame read during the turn is neither layout.
    private func turnToLandscape(watching element: XCUIElement) {
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        var last = element.frame
        for _ in 0..<20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let now = element.frame
            if now == last { return }
            last = now
        }
        XCTFail("the screen never settled after the turn")
    }

    /// A plain line of text: on screen, with its words, and not a button.
    private func assertPlainLine(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let shown = element("scan.privacyNote", in: app)
        XCTAssertTrue(shown.waitUntilExists(timeout: 15), file: file, line: line)
        XCTAssertEqual(shown.label, note, file: file, line: line)
        XCTAssertEqual(shown.elementType, .staticText, "a line, not a button", file: file, line: line)
        XCTAssertTrue(shown.isHittable || shown.frame.intersects(app.frame), "on the screen", file: file, line: line)
        return shown
    }

    func testTheNoteStandsAboveStartBeforeTheScan() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-scanGuidanceHarness"])
        let shown = assertPlainLine(in: app)
        let start = element("scan.startButton", in: app)
        XCTAssertTrue(start.exists)
        XCTAssertLessThan(shown.frame.maxY, start.frame.minY, "read before Start")
        XCTAssertGreaterThan(shown.frame.minY, element("scan.guidanceText", in: app).frame.maxY - 1)
        save("scan-privacy-guidance-portrait")
        turnToLandscape(watching: start)
        XCTAssertLessThan(element("scan.privacyNote", in: app).frame.maxY, start.frame.minY)
        save("scan-privacy-guidance-landscape")
    }

    func testTheNoteStaysAlongTheBottomDuringTheScan() {
        let app = launch(["-uiTestingTemporaryDiskStore", "-scanCaptureHarness"])
        let shown = assertPlainLine(in: app)
        // Task 109: the hint of what is still missing (the countdown went).
        let hint = element("scan.finishHint", in: app)
        XCTAssertTrue(hint.exists)
        XCTAssertEqual(hint.label, "Still missing: the walls, the floor. Without them the scan can't be checked.")
        XCTAssertGreaterThanOrEqual(shown.frame.minY, hint.frame.maxY, "under the other hint, not over it")
        XCTAssertGreaterThan(shown.frame.minY, app.frame.height * 0.8, "the middle of the picture stays clear")
        XCTAssertLessThanOrEqual(shown.frame.maxY, app.frame.maxY)
        save("scan-privacy-capture-portrait")
        turnToLandscape(watching: shown)
        XCTAssertGreaterThan(element("scan.privacyNote", in: app).frame.minY, app.frame.height * 0.7)
        save("scan-privacy-capture-landscape")
    }

    func testTheNoteStandsOnTheCameraScreenAfterTheScan() {
        let app = launch(["-annotateFormHarness", "-uiTestingSlowConfirmation"])
        let shown = assertPlainLine(in: app)
        XCTAssertTrue(element("annotate.done", in: app).exists)
        XCTAssertGreaterThan(shown.frame.minY, app.frame.height * 0.5)
        save("scan-privacy-camera-screen")
    }
}
