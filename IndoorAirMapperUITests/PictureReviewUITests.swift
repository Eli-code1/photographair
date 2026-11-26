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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-seedPictureReview",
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

        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check), "every picture has its answer: \(check.value ?? "none")")
        check.tap()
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
        // Audit TEST-11: what was saved, read back from the room's picture book: the tapped picture and the untouched
        // sign stay, the untouched wall picture is allowed to share.
        let book = element("room.debug.pictureBook", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == 'stays 2, send 1'"), on: book, timeout: 5), "saved: \(book.value ?? "nothing")")
    }

    /// Task 88 (the owner, build 96: "before you click review pictures the tool should be READY!"): while the iPad still
    /// checks a picture, the card says so with a small line, never "couldn't check" (task 102: the button opens then too,
    /// and Review Pictures gives the checks 5 more seconds); once every picture has its answer, the button opens the grid
    /// at once with every mark on. The made-up check takes 30 seconds on the wall picture.
    func testWhileThePicturesAreCheckedTheCardSaysSoThenOpensReady() {
        let app = openRoom(extra: ["-seedPictureReviewSlowCheck"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(check.waitUntilExists(timeout: 10))
        let checking = element("room.picturesChecking", in: app)
        XCTAssertTrue(checking.waitUntilExists(timeout: 10), "a small line while the iPad checks")
        XCTAssertTrue(checking.label.hasPrefix("Checking "), checking.label)
        XCTAssertTrue(checking.label.hasSuffix(" picture") || checking.label.hasSuffix(" pictures"), checking.label)
        XCTAssertEqual(check.value as? String, "checking", "the card says the pictures are being checked")
        XCTAssertFalse(element("room.picturesNotChecked", in: app).exists, "nothing is \"couldn't check\" before Review Pictures opens")
        save("picture-review-checking")

        XCTAssertTrue(PictureCheckWait.untilReady(check), "ready once the slow check is done: \(check.value ?? "none")")
        XCTAssertTrue(checking.waitUntilGone(timeout: 5), "the line goes once every picture has its answer")
        check.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: 5), "the grid opens ready")
        XCTAssertFalse(element("pictureReview.looking", in: app).exists)
        XCTAssertFalse(element("pictureReview.incompleteChecks", in: app).exists, "every check finished before the grid opened")
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")
        save("picture-review-ready-after-checking")
        element("pictureReview.done", in: app).tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitUntilGone(timeout: 10))
    }

    /// Task 107, the owner's decision of 2026-11-25 ("the default for a picture is uploaded to LabKey, and only if the
    /// model flags it is it marked to not be uploaded"): when Review Pictures opens before a check is done, the picture it
    /// hasn't finished shows as marked to upload (here, with uploads off, allowed to share) after the 5 seconds, with the
    /// notice saying so, and Done saves it with the rest; only the sign the check flagged stays. Here the button doesn't
    /// wait (`-seedPictureReviewOpensAtOnce`), and the made-up check never finishes the wall picture while the test looks
    /// (`-seedPictureReviewStuckCheck`).
    func testAPictureTheCheckHasntFinishedIsMarkedToUploadAndDoneSavesIt() {
        let app = openRoom(extra: ["-seedPictureReviewStuckCheck", "-seedPictureReviewOpensAtOnce"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check, timeout: 10))
        check.tap()
        let notice = element("pictureReview.incompleteChecks", in: app)
        XCTAssertTrue(notice.waitUntilExists(timeout: 15), "the grid opens after five seconds")
        XCTAssertTrue(notice.label.contains("allowed to share"), notice.label)
        XCTAssertTrue(notice.label.contains("keep them on this iPad"), notice.label)
        let tally = element("pictureReview.tally", in: app)
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.", "the unchecked wall and the floor may go, the sign stays")
        save("picture-review-unchecked-marked-to-upload")
        element("pictureReview.done", in: app).tap()
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitUntilGone(timeout: 10), "Done saved every picture, the unchecked one too")
        let book = element("room.debug.pictureBook", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == 'stays 1, send 2'"), on: book, timeout: 5), "saved: \(book.value ?? "nothing")")
    }

    /// Task 102, second review should-fix 1: the notice follows the person's taps too. With the wall picture's check still
    /// waiting, the notice shows; after Deselect All every picture is the person's own choice, so the notice goes at once.
    func testDeselectAllTakesAwayTheUnfinishedNotice() {
        let app = openRoom(extra: ["-seedPictureReviewStuckCheck", "-seedPictureReviewOpensAtOnce"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check, timeout: 10))
        check.tap()
        let notice = element("pictureReview.incompleteChecks", in: app)
        XCTAssertTrue(notice.waitUntilExists(timeout: 15), "the grid opens after five seconds")
        let all = element("pictureReview.allButton", in: app)
        XCTAssertTrue(all.waitUntilExists(timeout: 5))
        XCTAssertEqual(all.label, "Deselect All", "the sign is marked to stay on this iPad")
        all.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == '0 stay on this iPad, 3 allowed to share.'"), on: tally, timeout: 5), tally.label)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: notice, timeout: 5),
                      "every picture is the person's choice now, so the notice goes: \(notice.label)")
        save("picture-review-notice-after-deselect-all")
    }

    /// Task 102 (Eli, 2026-11-25): one button, as in Photos. Deselect All while any picture is marked to stay on this
    /// iPad marks every one for sharing, the sign the check held included ("We have approval for this"); Select All then
    /// keeps every one on this iPad; a single tap still changes one picture, and Done saves.
    func testSelectAllAndDeselectAllToggleEveryPicture() {
        let app = openRoom()
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check), "every picture has its answer: \(check.value ?? "none")")
        check.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally))
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")
        let all = element("pictureReview.allButton", in: app)
        XCTAssertEqual(all.label, "Deselect All", "the sign is marked to stay on this iPad")
        save("picture-review-6-before-deselect-all")

        all.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == '0 stay on this iPad, 3 allowed to share.'"), on: tally, timeout: 5), tally.label)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Stays on this iPad'")).count, 0)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Select All'"), on: all, timeout: 5), all.label)
        save("picture-review-7-after-deselect-all")

        all.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == '3 stay on this iPad, 0 allowed to share.'"), on: tally, timeout: 5), tally.label)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Deselect All'"), on: all, timeout: 5), all.label)
        save("picture-review-8-after-select-all")

        app.buttons.matching(NSPredicate(format: "identifier == 'pictureReview.tile' AND label == 'Stays on this iPad'")).firstMatch.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == '2 stay on this iPad, 1 allowed to share.'"), on: tally, timeout: 5), tally.label)
        element("pictureReview.done", in: app).tap()
        let book = element("room.debug.pictureBook", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == 'stays 2, send 1'"), on: book, timeout: 10), "saved: \(book.value ?? "nothing")")
    }

    /// The same bytes are one tile on the screen, so the card counts them once too.
    func testTheCardCountsThePicturesTheScreenShows() {
        let app = openRoom(extra: ["-seedPictureReviewCopies"])
        let card = element("room.picturesWaiting", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        XCTAssertTrue(card.label.contains("3 pictures wait"), card.label)
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check))
        check.tap()
        XCTAssertTrue(element("pictureReview.tally", in: app).waitUntilExists(timeout: PictureCheckWait.tally))
        XCTAssertEqual(app.buttons.matching(identifier: "pictureReview.tile").count, 3)
        save("picture-review-5-card-counts-the-screen")
    }

    /// Build 75: a vent's crop, a photo and a scan picture sit under their own titles, every tile the
    /// same size, and a tap in any group moves the one tally.
    func testPicturesGoInLabeledGroupsWithSameSizeTilesAndOneTally() {
        let app = openRoom(extra: ["-seedPictureReviewGroups"])
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check))
        check.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally))
        XCTAssertEqual(element("pictureReview.group.vent", in: app).label, "Vent pictures")
        XCTAssertEqual(element("pictureReview.group.photo", in: app).label, "Your pictures")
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
        let check = element("room.checkPictures", in: app)
        XCTAssertTrue(PictureCheckWait.untilReady(check, timeout: 10), "the look ahead finished, so the button is ready")
        check.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: 5), "the marks are on when the screen opens")
        XCTAssertFalse(element("pictureReview.looking", in: app).exists, "the screen had nothing left to look at")
        XCTAssertEqual(tally.label, "1 stays on this iPad, 2 allowed to share.")
        save("picture-review-6-marks-ready")
        element("pictureReview.later", in: app).tap()
        XCTAssertTrue(element("room.picturesWaiting", in: app).waitUntilExists(timeout: 10), "Not Now: every picture still waits")
    }
}
