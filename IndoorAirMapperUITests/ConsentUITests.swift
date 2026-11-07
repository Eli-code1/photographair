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
        let agree = element("consent.agree", in: app)
        let decline = element("consent.decline", in: app)
        XCTAssertTrue(agree.exists)
        XCTAssertTrue(decline.exists)
        XCTAssertEqual(agree.frame.width, decline.frame.width, accuracy: 1, "the same width")
        XCTAssertEqual(agree.frame.height, decline.frame.height, accuracy: 1, "the same height")

        element("consent.policyLink", in: app).tap()
        XCTAssertTrue(element("privacyPolicy.draftNotice", in: app).waitUntilExists(timeout: 5), "the text from the app's bundle, marked draft")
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
        XCTAssertEqual(line.label, "Check your pictures first: only the ones you've looked at go in the file.")
        let roomRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "sharePictures.check.")).firstMatch
        XCTAssertTrue(roomRow.waitUntilExists(timeout: 5))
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
        let counts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "1 picture, 1 answered picture")).firstMatch
        XCTAssertTrue(counts.exists, "the pictures let go")
        save("share-pictures-after-the-check", of: app)
        element("sharePictures.shareButton", in: app).tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitUntilExists(timeout: 15), "the share sheet opens with the file")
    }

    func testDecliningUsesTheAppSendsNothingAndSettingsCanChangeIt() {
        let app = launch(forgets: true)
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

        app = launch(policyVersion: 2)
        XCTAssertTrue(element("consent.title", in: app).waitUntilExists(timeout: 10), "a new version of the policy asks again")
        app.terminate()
    }

    /// Task b85a: a room recorded into while sending was off stays on the iPad after sending is turned
    /// on. The stub of the lab answers every request and keeps no list, so the test reads what the app
    /// shows: the room's calm line, and no Check pictures card for it.
    func testARoomRecordedWhileOffStaysAfterTurningSendingOn() {
        let app = launch(forgets: true, extra: ["-uiTestingStubShowsSends"])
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
        XCTAssertFalse(element("room.staysOnThisIPad", in: app).exists, "no line while sending is off")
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
        XCTAssertEqual(label(of: "settings.syncStubSends", in: app), "rooms=0 projects=1", "nothing of the room reached the lab")
        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        XCTAssertTrue(viewRoom.waitUntilExists(timeout: 10))
        viewRoom.tap()
        let line = element("room.staysOnThisIPad", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10), "the room says it stays")
        XCTAssertEqual(line.label, "Recorded while Send to the lab was off, so it stays on this iPad.")
        XCTAssertFalse(element("room.picturesWaiting", in: app).exists, "no check of pictures that never go")
        save("room-stays-on-this-ipad", of: app)
    }

    func testThePolicyOpensFromSettings() {
        let app = launch(forgets: true)
        XCTAssertTrue(element("consent.agree", in: app).waitUntilExists(timeout: 10))
        element("consent.agree", in: app).tap()
        openSettings(in: app)
        let link = element("settings.privacyPolicyLink", in: app)
        app.scrollGently(to: link, in: app)
        link.tap()
        XCTAssertTrue(element("privacyPolicy.draftNotice", in: app).waitUntilExists(timeout: 5))
    }
}
