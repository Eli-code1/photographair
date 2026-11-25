import XCTest

/// Task b114 (the owner, 2026-11-20: "I forgot to check pictures"): the reminder rides on moments the person is already
/// in. The scan-finished screen and the project screen say how many pictures wait for a check, with Check Pictures right
/// under the line, and Settings says how many wait in place of "Everything sent". The room folder is made up
/// (`-seedPictureReview`: three pictures nobody has checked), and the build has a key (`-uiTestingLabKeyKey`, a stub that
/// answers everything itself, so nothing reaches the network). Every picture is attached, in light and in dark.
@MainActor
final class PictureCheckReminderUITests: XCTestCase {
    private let seeded = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-seedPictureReview",
                          "-uiTestingLabKeyKey", "ui-test-key", "-uiTestingCurrentBuild", "0"]
    private let looks: [(name: String, appearance: XCUIDevice.Appearance)] = [("light", .light), ("dark", .dark)]

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.appearance = .light }
    }

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "\(name)-\(device)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openProject(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        return app
    }

    func testTheProjectScreenSaysWhichRoomsPicturesWaitAndOpensTheCheck() {
        for look in looks {
            XCUIDevice.shared.appearance = look.appearance
            let app = openProject(seeded)
            let line = element("project.picturesWaiting", in: app)
            XCTAssertTrue(line.waitUntilExists(timeout: 15))
            XCTAssertEqual(line.label, "3 pictures from HVAC Candidate Test Room wait for your check before upload to LabKey.")
            save("reminder-project-screen-\(look.name)", app)

            let review = app.buttons["project.checkPictures"]
            XCTAssertEqual(review.label, "Review Pictures")
            XCTAssertTrue(PictureCheckWait.untilReady(review), "usable once every picture has its answer: \(review.value ?? "none")")
            review.tap()
            XCTAssertTrue(app.navigationBars["Review Pictures"].waitUntilExists(timeout: 5))
            let tally = element("pictureReview.tally", in: app)
            XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally), "the room's own Check Pictures opens")
            XCTAssertTrue(tally.label.contains("will upload to LabKey"))
            save("reminder-picture-grid-\(look.name)", app)
            if look.name == "light" {
                // Not Now leaves every picture waiting, so the line stays.
                element("pictureReview.later", in: app).tap()
                XCTAssertTrue(line.waitUntilExists(timeout: 10), "Not Now: the pictures still wait")
            } else {
                element("pictureReview.done", in: app).tap()
                XCTAssertTrue(line.waitUntilGone(timeout: 10), "Done saves the marks for every picture in the grid")
            }
            app.terminate()
        }
    }

    func testSettingsSaysHowManyPicturesWaitInPlaceOfEverythingSent() {
        for look in looks {
            XCUIDevice.shared.appearance = look.appearance
            let app = XCUIApplication()
            app.launchArguments = seeded
            app.launch()
            let settings = element("projects.settingsButton", in: app)
            XCTAssertTrue(settings.waitUntilExists(timeout: 10))
            settings.tap()
            let status = element("settings.syncStatus", in: app)
            XCTAssertTrue(status.waitUntilExists(timeout: 10))
            XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == '3 pictures wait for your check'"), on: status, timeout: 30), status.label)
            save("reminder-settings-status-\(look.name)", app)
            app.terminate()
        }
    }

    func testTheScanFinishedScreenSaysHowManyPicturesWait() {
        for look in looks {
            XCUIDevice.shared.appearance = look.appearance
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness", "-scanCompleteCandidates", "-seedHVACCandidates", "-seedPictureReview", "-uiTestingLabKeyKey", "ui-test-key"]
            app.launch()
            XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 15))
            let line = element("scan.picturesWaiting", in: app)
            XCTAssertTrue(line.waitUntilExists(timeout: 15))
            XCTAssertEqual(line.label, "3 pictures from this room wait for your check before upload to LabKey.")
            let check = element("scan.checkPictures", in: app)
            XCTAssertTrue(check.exists)
            XCTAssertEqual(check.label, "Review Pictures")
            for _ in 0..<4 where !check.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(check.isHittable)
            save("reminder-scan-finished-\(look.name)", app)
            app.terminate()
        }
    }

    /// With sending off nothing goes, so nothing reminds (as the room screen's card).
    func testNothingRemindsWithoutAKey() {
        let app = openProject(["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedHVACCandidates", "-seedPictureReview"])
        XCTAssertTrue(element("project.viewRoom.HVAC Candidate Test Room", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("project.picturesWaiting", in: app).waitUntilExists(timeout: 3))
    }
}
