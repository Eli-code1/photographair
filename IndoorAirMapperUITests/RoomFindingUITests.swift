import XCTest

/// Task 53: the annotation screen while the app finds a room again with the map saved with its
/// scan. The simulator has no ARKit that can do that, so the DEBUG form harness plays the
/// search (`-annotateFormHarness`: "Come Back", "+60 s", "Found"). What ARKit does on the iPad
/// is the device self test `comeBack`. Audit TEST-11: so every test here checks what the screen does with the
/// stand-in's answers, and its name says so; none of them shows that a room is found.
@MainActor
final class RoomFindingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness"]
        app.launch()
        XCTAssertTrue(element("harness.samplerForm").waitUntilExists(timeout: 15))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func readout() -> [String: String] {
        var values: [String: String] = [:]
        for pair in element("harness.readout").label.split(separator: " ") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        return values
    }

    private func waitForLine(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let status = element("annotate.findingRoom")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", text), on: status, timeout: 5), "the line is \"\(status.label)\"", file: file, line: line)
    }

    private func waitForReadout(_ key: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, readout()[key] != value {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(readout()[key], value, key, file: file, line: line)
    }

    func testWhileTheStandInSearchesTheScreenSaysOneCalmLineThenAsksThenOffersOnlyTheWaysOut() {
        element("harness.comeBack").tap()
        waitForLine("Finding the room. Look around slowly, the way you did when you scanned it.")
        XCTAssertTrue(element("annotate.findingRoomProgress").exists)
        XCTAssertFalse(element("annotate.findingRoom.keepLooking").exists)
        XCTAssertFalse(element("annotate.tool.sampler").exists, "nothing to place while the app looks")

        element("harness.findingPlus60").tap()
        waitForLine("The iPad hasn't found this room yet. Keep looking around, or place in Review in 3D instead.")
        XCTAssertEqual(element("annotate.findingRoom.keepLooking").label, "Keep Looking")
        XCTAssertEqual(element("annotate.findingRoom.openReview").label, "Open Review in 3D")
        XCTAssertFalse(element("annotate.findingRoom.scanAgain").exists)

        element("annotate.findingRoom.keepLooking").tap()
        waitForLine("Finding the room. Look around slowly, the way you did when you scanned it.")

        element("harness.findingPlus60").tap()
        element("harness.findingPlus60").tap()
        waitForLine("The iPad couldn't find this room. Place in Review in 3D, or scan the room again.")
        XCTAssertEqual(element("annotate.findingRoom.openReview").label, "Open Review in 3D")
        XCTAssertEqual(element("annotate.findingRoom.scanAgain").label, "Scan Again")
        XCTAssertFalse(element("annotate.findingRoom.keepLooking").exists)
        XCTAssertEqual(readout()["finding"], "notFound")

        element("annotate.findingRoom.openReview").tap()
        waitForReadout("events", "openReview")
    }

    func testWhenTheStandInFindsTheRoomPlacingOpensAndTheSamplerSaysItWasPlacedAfterComingBack() {
        element("harness.comeBack").tap()
        waitForLine("Finding the room. Look around slowly, the way you did when you scanned it.")
        element("harness.roomFound").tap()
        waitForReadout("finding", "found")
        waitForReadout("markersShown", "true")
        XCTAssertFalse(element("annotate.findingRoom").exists, "the screen of placing takes over")
        element("harness.saveSamplerNow").tap()
        waitForReadout("afterComingBack", "true")
    }

    /// Build 75: a map not marked as the scan's gets the offer at the first failed check, with Try
    /// Again still there. The harness's room has annotations, so the button is "Scan as New Room",
    /// and it goes the way "Scan Again" goes.
    func testAFailedCheckOnAMapNotMarkedSaysWhatFixesIt() {
        element("harness.checkFailsMapNotKnown").tap()
        let line = element("annotate.savedMapLine")
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "This room's saved map may be off: scan it again to place things here.")
        XCTAssertTrue(element("annotate.retryWorldFrame").exists)
        let button = element("annotate.savedMapScan")
        XCTAssertEqual(button.label, "Scan as New Room")
        button.tap()
        waitForReadout("events", "scanAgain")
    }

    /// Build 75: a map of the scan keeps its wording after one failure, and gets the offer after two.
    func testAMapOfTheScanGetsTheOfferOnlyAfterTheFailuresRepeat() {
        element("harness.checkFailsMapOfScan").tap()
        let retry = element("annotate.retryWorldFrame")
        XCTAssertTrue(retry.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("annotate.savedMapLine").exists)
        XCTAssertFalse(element("annotate.savedMapScan").exists)
        retry.tap()
        XCTAssertTrue(element("annotate.savedMapLine").waitUntilExists(timeout: 5))
        XCTAssertTrue(element("annotate.savedMapScan").exists)
    }

    func testClosingTheScreenBeforeTheStandInFoundTheRoomEndsTheVisit() {
        element("harness.comeBack").tap()
        waitForLine("Finding the room. Look around slowly, the way you did when you scanned it.")
        element("annotate.done").tap()
        waitForReadout("visitEnded", "true")
    }
}
