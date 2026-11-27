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

    /// Task 120 (audit S10): the line names the harness's room.
    private let lookAround = "Finding Classroom 101. Look around slowly, the way you did when you scanned it."
    /// Task 120 (audit M3): after 180 s the search goes on, beside the ways out.
    private let stillNotFound = "The iPad still hasn't found this room. Keep looking around, place in Review in 3D, or scan the room again."

    /// Kept in the result bundle.
    private func save(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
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

    func testWhileTheStandInSearchesTheScreenSaysOneCalmLineThenAsksThenOffersTheWaysOutBesideKeepLooking() {
        element("harness.comeBack").tap()
        waitForLine(lookAround)
        save("t120-finding-names-the-room")
        XCTAssertTrue(element("annotate.findingRoomProgress").exists)
        XCTAssertFalse(element("annotate.findingRoom.keepLooking").exists)
        XCTAssertFalse(element("annotate.tool.sampler").exists, "nothing to place while the app looks")

        element("harness.findingPlus60").tap()
        waitForLine("The iPad hasn't found this room yet. Keep looking around, or place in Review in 3D instead.")
        XCTAssertEqual(element("annotate.findingRoom.keepLooking").label, "Keep Looking")
        XCTAssertEqual(element("annotate.findingRoom.openReview").label, "Open Review in 3D")
        XCTAssertFalse(element("annotate.findingRoom.scanAgain").exists)

        element("annotate.findingRoom.keepLooking").tap()
        waitForLine(lookAround)

        element("harness.findingPlus60").tap()
        element("harness.findingPlus60").tap()
        waitForLine(stillNotFound)
        XCTAssertEqual(element("annotate.findingRoom.openReview").label, "Open Review in 3D")
        XCTAssertEqual(element("annotate.findingRoom.scanAgain").label, "Scan Again")
        XCTAssertEqual(element("annotate.findingRoom.keepLooking").label, "Keep Looking", "task 120: the search goes on")
        XCTAssertEqual(readout()["finding"], "notFound")
        save("t120-after-180-seconds")

        element("annotate.findingRoom.openReview").tap()
        waitForReadout("events", "openReview")
    }

    /// Task 110: when the stand-in hasn't found the room after 15 s (here 60 s), the screen adds one quiet question
    /// with its button. Task 120 (audit M3): after 180 s it stays beside the ways out.
    func testWhileTheStandInSearchesTheScreenOffersToLineUpByCornersAlsoAfter180Seconds() {
        element("harness.comeBack").tap()
        waitForLine(lookAround)
        XCTAssertFalse(element("annotate.cornerOffer").exists, "no offer at the start")

        element("harness.findingPlus60").tap()
        waitForLine("The iPad hasn't found this room yet. Keep looking around, or place in Review in 3D instead.")
        XCTAssertTrue(element("annotate.cornerOffer").waitUntilExists(timeout: 5))
        XCTAssertEqual(element("annotate.cornerOffer").label, "Can't find the room yet? Tap two of its corners to line it up.")
        XCTAssertEqual(element("annotate.cornerOffer.lineUp").label, "Line Up by Corners")

        element("annotate.findingRoom.keepLooking").tap()
        element("harness.findingPlus60").tap()
        element("harness.findingPlus60").tap()
        waitForLine(stillNotFound)
        XCTAssertTrue(element("annotate.cornerOffer.lineUp").waitUntilExists(timeout: 5), "after 180 s the corners stay")
        XCTAssertFalse(element("annotate.cornerOffer").exists, "review m10: without their question, so the banner has one line")
        XCTAssertTrue(element("annotate.findingRoom.keepLooking").exists)
        save("t120-review-180-seconds")
    }

    /// Task 120 (audit M3): a match after 180 s still opens placing, and Keep Looking then asks again 120 s later.
    func testAMatchOfTheStandInAfter180SecondsStillOpensPlacing() {
        element("harness.comeBack").tap()
        waitForLine(lookAround)
        element("harness.findingPlus60").tap()
        element("harness.findingPlus60").tap()
        element("harness.findingPlus60").tap()
        waitForLine(stillNotFound)
        element("annotate.findingRoom.keepLooking").tap()
        waitForLine(lookAround)
        element("harness.findingPlus60").tap()
        waitForLine(lookAround)
        element("harness.findingPlus60").tap()
        waitForLine(stillNotFound)
        element("harness.roomFound").tap()
        waitForReadout("finding", "found")
        waitForReadout("markersShown", "true")
        XCTAssertFalse(element("annotate.findingRoom").exists, "the screen of placing takes over")
    }

    /// Task 120 (audit S7): a room that stays dim gets one calm suggestion under the line.
    func testADimRoomOfTheStandInGetsOneCalmSuggestion() {
        element("harness.comeBack").tap()
        waitForLine(lookAround)
        element("harness.dimRoom").tap()
        let light = element("annotate.lightLine")
        XCTAssertTrue(light.waitUntilExists(timeout: 6))
        XCTAssertEqual(light.label, "Turn on more lights if you can, so the iPad sees the room better.")
        save("t120-dim-room")
        element("harness.roomFound").tap()
        waitForReadout("finding", "found")
        waitForReadout("lightLine", "false")
    }

    /// Task 120 (audit S1): the stand-in check asks for the floor, then for the walls a moment later: the line shows
    /// the floor, holds it, then asks for both, and never flips back.
    func testTheLineDuringTheStandInCheckHoldsAndAsksForOneThing() {
        element("harness.frameVerifying").tap()
        let status = element("annotate.status")
        XCTAssertTrue(status.waitUntilExists(timeout: 5))
        element("harness.askFloor").tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "Point the iPad at the floor"), on: status, timeout: 5), status.label)
        save("t120-check-floor")
        element("harness.askWalls").tap()
        XCTAssertEqual(status.label, "Point the iPad at the floor", "held for at least 2.5 s")
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "Look around slowly at the walls and the floor"), on: status, timeout: 6), status.label)
        save("t120-check-walls-and-floor")
        element("harness.askFloor").tap()
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertEqual(status.label, "Look around slowly at the walls and the floor", "no flip back")
    }

    /// Task 120 (audit m7): a visit that came back and whose checks gave up offers Find the Room Again.
    func testAComeBackWhoseStandInChecksGaveUpOffersFindTheRoomAgain() {
        element("harness.comeBack").tap()
        waitForLine(lookAround)
        element("harness.roomFound").tap()
        waitForReadout("finding", "found")
        element("harness.frameGaveUp").tap()
        let again = element("annotate.findTheRoomAgain")
        XCTAssertTrue(again.waitUntilExists(timeout: 5))
        XCTAssertEqual(again.label, "Find the Room Again")
        XCTAssertTrue(element("annotate.openReview").exists, "review m8: Open Review in 3D stays, smaller")
        save("t120-review-given-up")
        again.tap()
        waitForLine(lookAround)
        XCTAssertEqual(readout()["finding"], "lookingAround")
    }

    func testWhenTheStandInFindsTheRoomPlacingOpensAndTheSamplerSaysItWasPlacedAfterComingBack() {
        element("harness.comeBack").tap()
        waitForLine(lookAround)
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
        waitForLine(lookAround)
        element("annotate.done").tap()
        waitForReadout("visitEnded", "true")
    }
}
