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
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        let candidates = element("room.hvacCandidatesButton", in: app)
        XCTAssertTrue(candidates.waitForExistence(timeout: 5))
        candidates.tap()
        XCTAssertTrue(app.staticTexts["Possible features detected: 3"].waitForExistence(timeout: 10))
        return app
    }

    func testRowsShowAPictureAndANumberAndThePlaceholder() {
        let app = openReview()
        for number in 1...3 {
            XCTAssertTrue(element("hvacReview.number.\(number)", in: app).exists, "number \(number)")
        }
        XCTAssertTrue(element("hvacReview.picture.1", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("hvacReview.picture.2", in: app).exists)
        XCTAssertFalse(element("hvacReview.picture.3", in: app).exists)
        XCTAssertTrue(app.staticTexts["No picture was saved for this candidate."].exists)
        // Task 56: two lines, where and how big, and one word.
        let place = element("hvacReview.place.1", in: app)
        XCTAssertTrue(place.exists)
        XCTAssertNotNil(place.label.range(of: #"^[A-Z][a-z ]+, \d+[.,]\d+ by \d+[.,]\d+ m$"#, options: .regularExpression), place.label)
        XCTAssertTrue(["Likely", "Possible", "Unlikely"].contains(element("hvacReview.confidence.1", in: app).label))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "m above the floor")).firstMatch.exists, "no third line")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "%")).firstMatch.exists, "never a percent")
        attachScreenshot("task18-review-rows", of: app)
    }

    func testLargePictureOpensAndCloses() {
        let app = openReview()
        let picture = element("hvacReview.picture.1", in: app)
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        picture.tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Candidate 1"].exists)
        attachScreenshot("task18-large-picture", of: app)
        element("hvacPicture.doneButton", in: app).tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Possible features detected: 3"].exists)
    }

    func testShowInRoomHighlightsTheChosenCandidateAndConfirmsFromThere() {
        let app = openReview()
        element("hvacReview.showInRoom.2", in: app).tap()
        let highlighted = element("hvacRoom.highlighted", in: app)
        XCTAssertTrue(highlighted.waitForExistence(timeout: 10))
        XCTAssertEqual(highlighted.label, "Candidate 2")
        XCTAssertEqual(element("hvacRoom.marker.2", in: app).value as? String, "highlighted")
        // The camera now looks at candidate 2 from close by, so the others may be out of view;
        // they are still drawn.
        XCTAssertEqual(element("hvacRoom.drawnCount", in: app).value as? String, "3", "other candidates are drawn too")
        XCTAssertTrue(element("hvacRoom.miniMap", in: app).exists, "the small map")
        XCTAssertEqual(element("hvacRoom.miniMap", in: app).value as? String, "Candidate 2")
        attachScreenshot("task18-show-in-room", of: app)
        let picture = element("hvacRoom.picture", in: app)
        XCTAssertTrue(picture.exists, "the picture beside the place")
        picture.tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitForExistence(timeout: 5))
        element("hvacPicture.doneButton", in: app).tap()
        XCTAssertTrue(element("hvacPicture.large", in: app).waitForNonExistence(timeout: 5))

        element("hvacRoom.confirmButton", in: app).tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitForExistence(timeout: 5))
        attachScreenshot("task18-confirm-sheet", of: app)
        element("hvacConfirm.saveButton", in: app).tap()
        XCTAssertTrue(element("hvacRoom.noSelection", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("hvacRoom.marker.2", in: app).exists)
        element("hvacRoom.closeButton", in: app).tap()
        XCTAssertTrue(app.staticTexts["Possible features detected: 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("hvacReview.number.3", in: app).exists, "numbers do not shift after a decision")
        XCTAssertFalse(element("hvacReview.number.2", in: app).exists)
    }

    /// Task 56: the list says little; the details fold the reasons under "Why", closed at first.
    func testTheDetailsFoldTheReasonsUnderWhy() {
        let app = openReview()
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(element("hvacReview.place.1", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Candidate confidence")).firstMatch.exists)
        attachScreenshot("t56-list", of: app)
        element("hvacReview.showInRoom.1", in: app).tap()
        XCTAssertTrue(element("hvacRoom.highlighted", in: app).waitForExistence(timeout: 10))
        let why = element("hvacRoom.why", in: app)
        XCTAssertTrue(why.waitForExistence(timeout: 5))
        XCTAssertEqual(why.value as? String, "closed")
        XCTAssertFalse(element("hvacRoom.whyReason", in: app).exists, "closed at first")
        sleep(1)
        attachScreenshot("t56-details-why-closed", of: app)
        why.tap()
        XCTAssertTrue(element("hvacRoom.whyReason", in: app).waitForExistence(timeout: 5))
        let reasons = app.descendants(matching: .any).matching(identifier: "hvacRoom.whyReason")
        XCTAssertLessThanOrEqual(reasons.count, 3, "at most three reasons")
        sleep(1)
        attachScreenshot("t56-details-why-open", of: app)
        element("hvacRoom.confirmButton", in: app).tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Candidate confidence")).firstMatch.exists)
        XCTAssertTrue(element("hvacConfirm.placeAndSize", in: app).exists)
        sleep(1)
        attachScreenshot("t56-confirm-sheet", of: app)
        element("hvacConfirm.cancelButton", in: app).tap()
    }

    func testShowInRoomOpensAndClosesFiveTimes() {
        let app = openReview()
        for round in 1...5 {
            let number = round % 3 + 1
            element("hvacReview.showInRoom.\(number)", in: app).tap()
            let highlighted = element("hvacRoom.highlighted", in: app)
            XCTAssertTrue(highlighted.waitForExistence(timeout: 10), "round \(round)")
            XCTAssertEqual(highlighted.label, "Candidate \(number)")
            if round <= 3 {
                sleep(1)
                attachScreenshot("task18-show-in-room-candidate-\(number)", of: app)
            }
            element("hvacRoom.closeButton", in: app).tap()
            XCTAssertTrue(element("hvacReview.showInRoom.\(number)", in: app).waitForExistence(timeout: 5), "round \(round)")
        }
        XCTAssertTrue(app.staticTexts["Possible features detected: 3"].exists)
    }
}
