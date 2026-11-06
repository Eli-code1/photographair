import XCTest

/// The owner, 2026-10-31: the Check pictures card and screen ask the person to look for someone's
/// information too, not only people, and a tap keeps any picture on the iPad. The room folder is
/// made up (`-seedPictureReview`): two plain pictures and one of a drawn sign. Screenshots go to
/// PICTURE_REVIEW_SCREENSHOT_DIR when it is set (TEST_RUNNER_ in front of it on the command line),
/// and are always attached.
@MainActor
final class PictureReviewUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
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
        if let directory = ProcessInfo.processInfo.environment["PICTURE_REVIEW_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func openRoom(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-seedPictureReview"] + extra
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        return app
    }

    func testTheCardAndTheScreenAskForSomeonesInformationAndATapKeepsAPicture() {
        let app = openRoom()
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("3 pictures wait"), card.label)
        XCTAssertTrue(card.label.contains("someone or their information"), card.label)
        save("picture-review-1-card")

        element("room.checkPictures", in: app).tap()
        let hint = element("pictureReview.hint", in: app)
        XCTAssertTrue(hint.waitForExistence(timeout: 10))
        for thing in ["a person", "papers", "a screen", "a whiteboard", "a badge", "someone's information"] {
            XCTAssertTrue(hint.label.contains(thing), "\(thing) in: \(hint.label)")
        }
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitForExistence(timeout: PictureCheckWait.tally))
        XCTAssertEqual(app.buttons.matching(identifier: "pictureReview.tile").count, 3)
        // Seen 2026-10-31: the simulator runs Vision's text request, so the drawn sign stays and the
        // plain two can go. If this ever turns into "3 stay", the simulator began refusing it.
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 can go.")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Stays on this iPad'")).count, 1)
        save("picture-review-2-screen")

        // The person sees something the check can't, and keeps a picture marked as able to go.
        app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Can go'")).firstMatch.tap()
        let moved = NSPredicate(format: "label == '2 stay on this iPad, 1 can go.'")
        wait(for: [XCTNSPredicateExpectation(predicate: moved, object: tally)], timeout: 5)
        save("picture-review-3-after-a-tap")

        element("pictureReview.done", in: app).tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitForNonExistence(timeout: 10), "after Done nothing waits")
    }

    /// The same bytes are one tile on the screen, so the card counts them once too.
    func testTheCardCountsThePicturesTheScreenShows() {
        let app = openRoom(extra: ["-seedPictureReviewCopies"])
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.label.contains("3 pictures wait"), card.label)
        element("room.checkPictures", in: app).tap()
        XCTAssertTrue(element("pictureReview.tally", in: app).waitForExistence(timeout: PictureCheckWait.tally))
        XCTAssertEqual(app.buttons.matching(identifier: "pictureReview.tile").count, 3)
        save("picture-review-5-card-counts-the-screen")
    }

    /// Build 75: a vent's crop, a photo and a scan picture sit under their own titles, every tile the
    /// same size, and a tap in any group moves the one tally.
    func testPicturesGoInLabeledGroupsWithSameSizeTilesAndOneTally() {
        let app = openRoom(extra: ["-seedPictureReviewGroups"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        check.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitForExistence(timeout: PictureCheckWait.tally))
        XCTAssertEqual(element("pictureReview.group.vent", in: app).label, "Vent pictures")
        XCTAssertEqual(element("pictureReview.group.photo", in: app).label, "Your photos")
        XCTAssertEqual(element("pictureReview.group.scan", in: app).label, "Scan pictures")
        let tiles = app.buttons.matching(identifier: "pictureReview.tile")
        XCTAssertEqual(tiles.count, 5)
        let sizes = tiles.allElementsBoundByIndex.map(\.frame.size)
        for size in sizes {
            XCTAssertEqual(size.width, sizes[0].width, accuracy: 1)
            XCTAssertEqual(size.height, sizes[0].height, accuracy: 1)
        }
        save("picture-review-4-groups")

        let before = tally.label
        tiles.element(boundBy: 0).tap()
        let moved = NSPredicate(format: "label != %@", before)
        wait(for: [XCTNSPredicateExpectation(predicate: moved, object: tally)], timeout: 5)
        element("pictureReview.done", in: app).tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitForNonExistence(timeout: 10), "after Done nothing waits")
    }

    func testNotNowLeavesThePicturesWaiting() {
        let app = openRoom()
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        check.tap()
        let later = element("pictureReview.later", in: app)
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        later.tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitForExistence(timeout: 10))
    }
}
