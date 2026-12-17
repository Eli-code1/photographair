import XCTest

/// The first-launch ask. A fake key makes this a build that can send; the session of the fake key
/// answers everything itself, so nothing reaches the network. The demo project on a temporary disk
/// store has files, so "Last sent" shows that something really was sent. The answer is kept in a defaults
/// suite of its own, so a relaunch shows whether it lasted. Screenshots go to
/// CONSENT_SCREENSHOT_DIR when set, and into the result bundle.
@MainActor
final class ConsentUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(forgets: Bool = false, policyVersion: Int? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-uiTestingLabKeyKey", "ui-test-key", "-uiTestingConsentAsks", "-releaseNotes.lastSeenBuild", "999999"]
        if forgets { app.launchArguments += ["-uiTestingConsentForgets"] }
        if let policyVersion { app.launchArguments += ["-uiTestingConsentPolicyVersion", String(policyVersion)] }
        app.launchArguments += extra
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, of app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["CONSENT_SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func openSettings(in app: XCUIApplication) {
        XCTAssertTrue(element("projects.settingsButton", in: app).waitUntilExists(timeout: 10))
        element("projects.settingsButton", in: app).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitUntilExists(timeout: 5))
    }

    private func label(of identifier: String, in app: XCUIApplication) -> String {
        let found = element(identifier, in: app)
        app.scrollGently(to: found, in: app)
        XCTAssertTrue(found.waitUntilExists(timeout: 5), identifier)
        return found.label
    }

    func testTheScreenAsksFirstWithTwoEqualButtonsAndTheFullPolicy() {
        let app = launch(forgets: true)
        XCTAssertTrue(element("consent.title", in: app).waitUntilExists(timeout: 10))
        XCTAssertFalse(element("projects.list", in: app).exists, "the app waits for the answer")
        save("consent-screen", of: app)
        // Task 90: the Where it goes row says each room's location goes to Apple Maps once for its street and town.
        let whereItGoes = label(of: "consent.row.1", in: app)
        XCTAssertTrue(whereItGoes.contains("the iPad sends the room's location to Apple Maps once"), whereItGoes)
        XCTAssertFalse(whereItGoes.contains("The app sends it to no one else."), whereItGoes)
        let agree = element("consent.agree", in: app)
        let decline = element("consent.decline", in: app)
        XCTAssertTrue(agree.exists)
        XCTAssertTrue(decline.exists)
        XCTAssertEqual(agree.frame.width, decline.frame.width, accuracy: 1, "the same width")
        XCTAssertEqual(agree.frame.height, decline.frame.height, accuracy: 1, "the same height")

        element("consent.policyLink", in: app).tap()
        XCTAssertTrue(element("privacyPolicy.scroll", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(app.staticTexts["Who we are"].waitUntilExists(timeout: 5), "the policy's text from the app's bundle")
        XCTAssertFalse(element("privacyPolicy.draftNotice", in: app).exists, "the policy has no DRAFT line")
        XCTAssertFalse(element("privacyPolicy.unreadable", in: app).exists)
        save("privacy-policy", of: app)
        element("privacyPolicy.done", in: app).tap()
        XCTAssertTrue(element("consent.agree", in: app).waitUntilExists(timeout: 5))
    }

    /// The one who says no gets the whole app, and nothing is sent. Settings shows it and can change it,
    /// and after agreeing the same rooms are sent.
    /// Only pictures someone looked at go in the file, whatever the answer about sending. Someone
    /// who said no gets no card on the room screen, so the Share pictures sheet offers the check.
    /// The room folder is made up: three photos, a vent picture and a scan picture, nobody looked.
    func testDecliningChecksPicturesFromTheShareSheetAndThenShares() {
        let app = launch(forgets: true, extra: ["-seedPictureReview", "-seedPictureReviewGroups"])
        XCTAssertTrue(element("consent.decline", in: app).waitUntilExists(timeout: 10))
        element("consent.decline", in: app).tap()
        openSettings(in: app)
        let settingsRow = element("settings.sharePictures", in: app)
        app.scrollGently(to: settingsRow, in: app)
        XCTAssertTrue(settingsRow.waitUntilExists(timeout: 10))
        settingsRow.tap()

        let line = element("sharePictures.sizeLine", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 15))
        XCTAssertEqual(line.label, "Open Review Pictures first: the file includes only pictures you approve.")
        let roomRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sharePictures.check.")).firstMatch
        XCTAssertTrue(roomRow.waitUntilExists(timeout: 5))
        // Task 88: while the iPad checks the pictures the row says so in place of the count.
        XCTAssertTrue(PictureCheckWait.untilReady(roomRow), "usable once every picture has its answer")
        XCTAssertTrue(roomRow.label.contains("Seeded room"), roomRow.label)
        XCTAssertTrue(roomRow.label.contains("5 pictures wait"), roomRow.label)
        save("share-pictures-check-first", of: app)

        // Xcode 27.1 reads a greyed button as enabled, so the test taps it: nothing goes yet.
        element("sharePictures.shareButton", in: app).tap()
        XCTAssertFalse(app.otherElements["ActivityListView"].waitUntilExists(timeout: 3), "no file without a picture")

        roomRow.tap()
        let tally = element("pictureReview.tally", in: app)
        XCTAssertTrue(tally.waitUntilExists(timeout: PictureCheckWait.tally))
        save("share-pictures-check-screen", of: app)
        // The plain vent and scan pictures are already marked as able to go (PictureReviewUITests).
        element("pictureReview.done", in: app).tap()

        let ready = NSPredicate(format: "label BEGINSWITH %@", "The file will be")
        XCTAssertTrue(QuickWait.until(ready, on: line, timeout: 20), line.label)
        XCTAssertFalse(roomRow.exists, "nothing waits now")
        let counts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "1 scan picture, 1 vent picture")).firstMatch
        XCTAssertTrue(counts.exists, "the pictures let go")
        save("share-pictures-after-the-check", of: app)
        element("sharePictures.shareButton", in: app).tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitUntilExists(timeout: 15), "the share sheet opens with the file")
    }

    func testDecliningUsesTheAppSendsNothingAndSettingsCanChangeIt() {
        let app = launch(forgets: true, extra: ["-uiTestingStubShowsSends"])
        XCTAssertTrue(element("consent.decline", in: app).waitUntilExists(timeout: 10))
        element("consent.decline", in: app).tap()
        XCTAssertTrue(element("projects.list", in: app).waitUntilExists(timeout: 10), "the app opens")
        openSettings(in: app)
        XCTAssertEqual(label(of: "settings.syncStatus", in: app), "Not sending to the lab")
        XCTAssertEqual(label(of: "settings.syncLastSent", in: app), "Nothing sent yet")
        XCTAssertFalse(element("settings.syncUseCellular", in: app).exists, "no switches for a thing that is off")
        save("settings-sending-off", of: app)

        // A while later still nothing: the status doesn't move on its own.
        let moved = expectation(for: NSPredicate(format: "label BEGINSWITH 'Last sent'"), evaluatedWith: element("settings.syncLastSent", in: app))
        moved.isInverted = true
        wait(for: [moved], timeout: 8)
        // Audit TEST-11: and nothing reached the lab (its stand-in counts every request), not only the app's own label.
        app.navigationBars.buttons.firstMatch.tap()
        openSettings(in: app)
        XCTAssertEqual(label(of: "settings.syncStubRequests", in: app), "requests=0", "declined: not one request to the lab")

        let toggle = element("settings.syncConsent", in: app)
        app.scrollGently(to: toggle, in: app)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label BEGINSWITH 'Last sent'"), on: element("settings.syncLastSent", in: app), timeout: 30))
        save("settings-sending-on", of: app)

        toggle.switches.firstMatch.tap()
        XCTAssertTrue(element("settings.syncStatus", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Not sending to the lab'"), on: element("settings.syncStatus", in: app), timeout: 10))
    }

    func testAgreeingSendsAndIsAskedOnceUntilThePolicyChanges() {
        var app = launch(forgets: true)
        XCTAssertTrue(element("consent.agree", in: app).waitUntilExists(timeout: 10))
        element("consent.agree", in: app).tap()
        openSettings(in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label BEGINSWITH 'Last sent'"), on: element("settings.syncLastSent", in: app), timeout: 30))
        app.terminate()

        app = launch()
        XCTAssertTrue(element("projects.list", in: app).waitUntilExists(timeout: 10), "asked once")
        XCTAssertFalse(element("consent.title", in: app).exists)
        app.terminate()

        app = launch(policyVersion: 99)
        XCTAssertTrue(element("consent.title", in: app).waitUntilExists(timeout: 10), "a new version of the policy asks again")
        app.terminate()
    }

    /// Task b85a, task b86a: declines, changes the demo room's number (so the room is recorded into while
    /// off), turns sending on in Settings, waits for "Everything sent" and reads that nothing of the room
    /// went, then opens the room. The stub of the lab keeps the paths of its PUTs (`-uiTestingStubShowsSends`).
    private func openARoomRecordedWhileOff(_ app: XCUIApplication) {
        XCTAssertTrue(element("consent.decline", in: app).waitUntilExists(timeout: 10))
        element("consent.decline", in: app).tap()

        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let viewRoom = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 10))
        viewRoom.tap()
        let roomNumber = app.textFields["room.roomNumberField"]
        XCTAssertTrue(roomNumber.waitUntilExists(timeout: 10))
        XCTAssertFalse(element("room.notSentQuestion", in: app).exists, "no question while sending is off")
        roomNumber.tap()
        roomNumber.typeKey("a", modifierFlags: .command)
        roomNumber.typeText("101C")
        // Back to the projects; the edit saves on its own as the screen goes.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        openSettings(in: app)
        let toggle = element("settings.syncConsent", in: app)
        app.scrollGently(to: toggle, in: app)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Everything sent'"), on: element("settings.syncStatus", in: app), timeout: 30))
        app.navigationBars.buttons.firstMatch.tap()
        // Settings again, drawn fresh: the lab's stub got the project's file and nothing of the room.
        openSettings(in: app)
        XCTAssertEqual(label(of: "settings.syncStubSends", in: app), "rooms=0 projects=1 roomRows=0", "nothing of the room reached the lab, no file and no row")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 10))
        viewRoom.tap()
    }

    /// Back to the projects, then Settings: what the lab's stub got by now.
    private func stubSendsAfterTheRun(_ app: XCUIApplication) -> String {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("project.viewRoom.Classroom 101", in: app).waitUntilExists(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        openSettings(in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Everything sent'"), on: element("settings.syncStatus", in: app), timeout: 30))
        app.navigationBars.buttons.firstMatch.tap()
        openSettings(in: app)
        return label(of: "settings.syncStubSends", in: app)
    }

    /// Task b86a: the room asks once whether to send it; Send to the Lab lets it go with the next run.
    func testARoomRecordedWhileOffAsksAndSendToTheLabSendsIt() {
        let app = launch(forgets: true, extra: ["-uiTestingStubShowsSends"])
        openARoomRecordedWhileOff(app)
        let question = element("room.notSentQuestion", in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 10), "the room asks")
        XCTAssertEqual(question.label, "This room hasn't been sent to the lab. Send it now?", "the project isn't held, so no line about it")
        XCTAssertTrue(element("room.keepOnThisIPad", in: app).exists)
        XCTAssertFalse(element("room.sendThisRoomToLab", in: app).exists, "no menu row while the question shows")
        save("room-question-before-the-answer", of: app)

        element("room.sendToLab", in: app).tap()
        XCTAssertTrue(question.waitUntilGone(timeout: 5), "answered, the question goes")
        XCTAssertFalse(element("room.sendThisRoomToLab", in: app).exists)
        save("room-after-send-to-the-lab", of: app)
        XCTAssertEqual(stubSendsAfterTheRun(app), "rooms=1 projects=1 roomRows=1", "the room went, files and rows, the project's file didn't go twice")
    }

    /// Task b86a: Keep on This iPad keeps the room and asks no more; the menu row asks again.
    func testKeepOnThisIPadKeepsTheRoomAndTheMenuRowAsksAgain() {
        let app = launch(forgets: true, extra: ["-uiTestingStubShowsSends"])
        openARoomRecordedWhileOff(app)
        let question = element("room.notSentQuestion", in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 10))
        element("room.keepOnThisIPad", in: app).tap()
        XCTAssertTrue(question.waitUntilGone(timeout: 5), "the question doesn't come back")
        XCTAssertFalse(element("room.picturesWaiting", in: app).exists, "no check of pictures that never go")
        let row = element("room.sendThisRoomToLab", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "the way back, in the room's menu")
        save("room-after-keep-on-this-ipad", of: app)
        XCTAssertEqual(row.label, "Send This Room to the Lab")
        save("room-menu-row", of: app)

        // The row asks the same question; Keep on This iPad leaves it as it was.
        row.tap()
        let alert = app.alerts["This room hasn't been sent to the lab. Send it now?"]
        XCTAssertTrue(alert.waitUntilExists(timeout: 5))
        save("room-menu-row-asks-again", of: app)
        alert.buttons["Keep on This iPad"].tap()
        XCTAssertTrue(alert.waitUntilGone(timeout: 5))
        XCTAssertTrue(row.exists)
        XCTAssertFalse(question.exists)

        row.tap()
        XCTAssertTrue(alert.waitUntilExists(timeout: 5))
        alert.buttons["Send to the Lab"].tap()
        XCTAssertTrue(row.waitUntilGone(timeout: 5))
        XCTAssertFalse(question.exists)
        XCTAssertEqual(stubSendsAfterTheRun(app), "rooms=1 projects=1 roomRows=1")
    }

    /// Task b86a, fix round 1: a room made while sending was off rewrites its project's details, so the
    /// question names the project's details that go with it.
    func testARoomMadeWhileOffNamesTheProjectDetailsThatGoWithIt() {
        let app = launch(forgets: true)
        XCTAssertTrue(element("consent.decline", in: app).waitUntilExists(timeout: 10))
        element("consent.decline", in: app).tap()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        element("project.addRoomButton", in: app).tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitUntilExists(timeout: 5))
        nameField.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["room.scanButton"].waitUntilExists(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        let viewRoom = element("project.viewRoom.Room 102", in: app)
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        openSettings(in: app)
        let toggle = element("settings.syncConsent", in: app)
        app.scrollGently(to: toggle, in: app)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == 'Everything sent'"), on: element("settings.syncStatus", in: app), timeout: 30))
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 10))
        viewRoom.tap()
        let question = element("room.notSentQuestion", in: app)
        XCTAssertTrue(question.waitUntilExists(timeout: 10))
        XCTAssertTrue(question.label.contains("This room hasn't been sent to the lab. Send it now?"), question.label)
        XCTAssertTrue(question.label.contains("Its project's details go too: the name, date, site, and notes."), question.label)
        save("room-question-with-the-project-line", of: app)
    }

    func testThePolicyOpensFromSettings() {
        let app = launch(forgets: true)
        XCTAssertTrue(element("consent.agree", in: app).waitUntilExists(timeout: 10))
        element("consent.agree", in: app).tap()
        openSettings(in: app)
        let link = element("settings.privacyPolicyLink", in: app)
        app.scrollGently(to: link, in: app)
        link.tap()
        XCTAssertTrue(app.staticTexts["Who we are"].waitUntilExists(timeout: 5), "the policy's text from the app's bundle")
    }
}
