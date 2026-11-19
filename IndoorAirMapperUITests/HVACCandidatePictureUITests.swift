import XCTest

/// Task 18: candidate pictures, numbers, and "Show in Room". Runs on a temporary on-disk store,
/// because the in-memory store has no files to show pictures from. The seeded pictures are drawn
/// in code; candidates 1 and 2 have one, candidate 3 has none (older data).
@MainActor
final class HVACCandidatePictureUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["DESIGN_E_SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func openReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 5))
        room.tap()
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitUntilExists(timeout: 5))
        candidates.tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].waitUntilExists(timeout: 10))
        return app
    }

    func testShowInRoomHighlightsTheChosenCandidateAndConfirmsFromThere() {
        let app = openReview()
        element("hvacReview.showInRoom.2", in: app).tap()
        let highlighted = element("hvacRoom.highlighted", in: app)
        XCTAssertTrue(highlighted.waitUntilExists(timeout: 10))
        XCTAssertEqual(highlighted.label, "Vent 2")
        XCTAssertEqual(element("hvacRoom.marker.2", in: app).value as? String, "highlighted")
        // Design batch E (review D, I12): the view opens on the whole room with candidate 2
        // highlighted in it; Center goes close. Every candidate is drawn.
        XCTAssertEqual(element("hvacRoom.drawnCount", in: app).value as? String, "3", "other candidates are drawn too")
        XCTAssertTrue(element("hvacRoom.miniMap", in: app).exists, "the small map")
        XCTAssertEqual(element("hvacRoom.miniMap", in: app).value as? String, "Vent 2")
        attachScreenshot("task18-show-in-room", of: app)
        let picture = element("hvacRoom.picture", in: app)
        XCTAssertTrue(picture.exists, "the picture beside the place")
        picture.tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitUntilExists(timeout: 5))
        element("hvacPicture.doneButton", in: app).tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitUntilGone(timeout: 5))

        element("hvacRoom.confirmButton", in: app).tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 5))
        attachScreenshot("task18-confirm-sheet", of: app)
        element("hvacConfirm.saveButton", in: app).tap()
        XCTAssertTrue(element("hvacRoom.noSelection", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("hvacRoom.marker.2", in: app).exists)
        element("hvacRoom.closeButton", in: app).tap()
        XCTAssertTrue(app.navigationBars["Possible Vents (2)"].waitUntilExists(timeout: 5))
        XCTAssertTrue(element("hvacReview.number.3", in: app).exists, "numbers do not shift after a decision")
        XCTAssertFalse(element("hvacReview.number.2", in: app).exists)
    }

    /// The rows show a picture, a number and the placeholder; the large picture opens and closes;
    /// task 56 and 66: the details and the confirm sheet show no reasons, the type is one picture
    /// question; Show in Room opens and closes five times. (Four tests until build 83, one after
    /// the other on one launch; nothing here confirms or rejects a vent.)
    func testRowsPicturesDetailsAndShowInRoomFiveTimes() {
        let app = openReview()
        for number in 1...3 {
            XCTAssertTrue(element("hvacReview.number.\(number)", in: app).exists, "number \(number)")
        }
        XCTAssertTrue(element("hvacReview.picture.1", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("hvacReview.picture.2", in: app).exists)
        XCTAssertFalse(element("hvacReview.picture.3", in: app).exists)
        XCTAssertTrue(element("hvacReview.noPicture", in: app).exists, "a grey picture symbol only")
        // Design A: one line, where and how big. Task b80 (item 14): the size in whole centimeters.
        let place = element("hvacReview.place.1", in: app)
        XCTAssertTrue(place.exists)
        XCTAssertNotNil(place.label.range(of: #"^[A-Z][a-z ]+, \d+ × \d+ cm$"#, options: .regularExpression), place.label)
        // Design A: no word of confidence on the list.
        for word in ["Likely", "Possible", "Unlikely"] { XCTAssertFalse(app.staticTexts[word].exists, word) }
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "m above the floor")).firstMatch.exists, "no third line")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "%")).firstMatch.exists, "never a percent")
        attachScreenshot("task18-review-rows", of: app)

        // The large picture.
        let picture = element("hvacReview.picture.1", in: app)
        XCTAssertTrue(picture.waitUntilExists(timeout: 5))
        picture.tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(app.navigationBars["Vent 1"].exists)
        attachScreenshot("task18-large-picture", of: app)
        element("hvacPicture.doneButton", in: app).tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitUntilGone(timeout: 5))
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].exists)

        // The details and the confirm sheet show no reasons.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(element("hvacReview.place.1", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Candidate confidence")).firstMatch.exists)
        element("hvacReview.showInRoom.1", in: app).tap()
        XCTAssertTrue(element("hvacRoom.highlighted", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("hvacRoom.why", in: app).exists, "no Why in the details")
        for reason in ["On the ceiling", "Looks like an air vent", "Steady over time", "Grille pattern seen", "Seen by the vent detector"] {
            XCTAssertFalse(app.staticTexts[reason].exists, "a reason line in the details: \(reason)")
        }
        element("hvacRoom.confirmButton", in: app).tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 5))
        XCTAssertFalse(element("ventSuggestion.because", in: app).exists, "no reason line in the confirm sheet")
        XCTAssertTrue(element("hvacConfirm.placeAndSize", in: app).exists)
        element("hvacConfirm.cancelButton", in: app).tap()
        XCTAssertTrue(element("hvacConfirm.cancelButton", in: app).waitUntilGone(timeout: 5), "no reasons: the confirm sheet closes")
        element("hvacRoom.closeButton", in: app).tap()
        XCTAssertTrue(element("hvacReview.showInRoom.1", in: app).waitUntilExists(timeout: 5), "no reasons: back on the list")

        // Show in Room, five times.
        for round in 1...5 {
            let number = round % 3 + 1
            element("hvacReview.showInRoom.\(number)", in: app).tap()
            let highlighted = element("hvacRoom.highlighted", in: app)
            XCTAssertTrue(highlighted.waitUntilExists(timeout: 10), "round \(round)")
            XCTAssertEqual(highlighted.label, "Vent \(number)")
            if round <= 3 {
                sleep(1)
                attachScreenshot("task18-show-in-room-candidate-\(number)", of: app)
            }
            element("hvacRoom.closeButton", in: app).tap()
            XCTAssertTrue(element("hvacReview.showInRoom.\(number)", in: app).waitUntilExists(timeout: 5), "round \(round)")
        }
        XCTAssertTrue(app.navigationBars["Possible Vents (3)"].exists)
    }
}
