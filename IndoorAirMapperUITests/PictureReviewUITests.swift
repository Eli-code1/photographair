import XCTest

/// The owner, 2026-10-31: the Check pictures card and screen ask the person to look for someone's
/// information too, with marks in the grid and an optional larger preview. The room folder is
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
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates", "-seedPictureReview",
                               "-uiTestingCurrentBuild", "0"] + extra
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.HVAC Candidate Test Room", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        return app
    }

    func testDoneSavesTheGridIncludingUntouchedMarksAndThePreviewIsOptional() {
        let app = openRoom()
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        XCTAssertTrue(card.label.contains("3 pictures wait"), card.label)
        XCTAssertTrue(card.label.contains("someone or their information"), card.label)
        save("picture-review-1-card")

        element("room.checkPictures", in: app).tap()
        let hint = element("pictureReview.hint", in: app)
        XCTAssertTrue(hint.waitUntilExists(timeout: 10))
        for thing in ["a person", "papers", "a screen", "a whiteboard", "a badge", "someone's information"] {
            XCTAssertTrue(hint.label.contains(thing), "\(thing) in: \(hint.label)")
        }
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally))
        XCTAssertEqual(app.buttons.matching(identifier: "pictureReview.tile").count, 3)
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Stays on this iPad'")).count, 1)
        save("picture-review-2-screen")

        let openPreview = element("pictureReview.preview", in: app)
        XCTAssertTrue(openPreview.exists)
        openPreview.tap()
        let preview = app.navigationBars["Review this picture"]
        XCTAssertTrue(preview.waitUntilExists(timeout: 5))
        let approve = element("pictureReview.approve", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "enabled == true"), on: approve, timeout: 5))
        preview.buttons["Close"].tap()
        XCTAssertTrue(preview.waitUntilGone(timeout: 5))
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")

        let shareable = app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Allowed to share'"))
        shareable.firstMatch.tap()
        let moved = NSPredicate(format: "label == '2 stay on this iPad, 1 allowed to share.'")
        XCTAssertTrue(QuickWait.until(moved, on: tally, timeout: 5))
        save("picture-review-3-after-a-tap")

        element("pictureReview.done", in: app).tap()
        XCTAssertTrue(card.waitUntilGone(timeout: 10), "Done saves the whole grid, including the untouched marks")
    }

    func testSlowCheckingOpensTheGridAndKeepsCompletedMarks() {
        let app = openRoom(extra: ["-seedPictureReviewSlowCheck"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(check.waitUntilExists(timeout: 10))
        check.tap()
        let notice = element("pictureReview.incompleteChecks", in: app)
        XCTAssertTrue(notice.waitUntilExists(timeout: 8), "a slow check should stop blocking the grid after five seconds")
        XCTAssertFalse(element("pictureReview.looking", in: app).exists)
        let tally = element("pictureReview.tally", in: app)
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")
        let done = element("pictureReview.done", in: app)
        XCTAssertTrue(done.isEnabled)
        save("picture-review-check-limit")
        done.tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitUntilGone(timeout: 10))
    }

    /// The same bytes are one tile on the screen, so the card counts them once too.
    func testTheCardCountsThePicturesTheScreenShows() {
        let app = openRoom(extra: ["-seedPictureReviewCopies"])
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        XCTAssertTrue(card.label.contains("3 pictures wait"), card.label)
        element("room.checkPictures", in: app).tap()
        XCTAssertTrue(element("pictureReview.tally", in: app).waitUntilExists(timeout: PictureCheckWait.tally))
        XCTAssertEqual(app.buttons.matching(identifier: "pictureReview.tile").count, 3)
        save("picture-review-5-card-counts-the-screen")
    }

    /// Build 75: a vent's crop, a photo and a scan picture sit under their own titles, every tile the
    /// same size, and a tap in any group moves the one tally.
    func testPicturesGoInLabeledGroupsWithSameSizeTilesAndOneTally() {
        let app = openRoom(extra: ["-seedPictureReviewGroups"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(check.waitUntilExists(timeout: 10))
        check.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally))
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
        tiles.matching(NSPredicate(format: "label == 'Allowed to share'")).firstMatch.tap()
        let moved = NSPredicate(format: "label != %@", before)
        XCTAssertTrue(QuickWait.until(moved, on: tally, timeout: 5))
        element("pictureReview.done", in: app).tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitUntilGone(timeout: 10))
    }

    /// Task b110 (the owner, 2026-11-18: "If you can do that beforehand, that would be very helpful"): the iPad looks at
    /// the pictures in the background from launch, so Check Pictures opens with its marks on and no wait. A person still
    /// decides: nothing changes before Done.
    func testCheckPicturesOpensWithTheMarksAlreadyOn() {
        let app = openRoom()
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        // Fix round 1 (review M6): the first pass of the look ahead has ended, not merely none is running.
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value BEGINSWITH 'passes: ' AND value != 'passes: 0'"), on: card, timeout: PictureCheckWait.tally),
                      "the look ahead ended: \(card.value ?? "none")")
        XCTAssertTrue(card.label.contains("3 pictures wait"), "the look ahead decides nothing: \(card.label)")
        element("room.checkPictures", in: app).tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: 5), "the marks are on when the screen opens")
        XCTAssertFalse(element("pictureReview.looking", in: app).exists, "the screen had nothing left to look at")
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")
        save("picture-review-6-marks-ready")
        element("pictureReview.later", in: app).tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitUntilExists(timeout: 10), "Not Now: every picture still waits")
    }
}
