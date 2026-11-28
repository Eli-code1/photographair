import XCTest

/// System Status, Diagnostics, and the storage-failure banner (spec §91, §95, §136).
@MainActor
final class SettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore"] + extraArguments
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Kept in the result bundle so each screen can be checked by eye after a run, and written to
    /// DESIGN_E_SCREENSHOT_DIR when it is set.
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

    /// Task 85: Settings is longer than an iPhone's screen, and a row below the fold is not in the
    /// tree until it is scrolled to. Nothing moves on an iPad, where the row is already there.
    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Settings"].waitUntilExists(timeout: 5))
        app.scrollGently(to: target, in: app)
    }

    private func header(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", title)).firstMatch
    }

    /// Design batch E: System Status and the learned answers are in Settings, Diagnostics.
    private func openDiagnostics(in app: XCUIApplication) {
        element("projects.settingsButton", in: app).tap()
        let link = element("settings.diagnosticsLink", in: app)
        scrollTo(link, in: app)
        XCTAssertTrue(link.waitUntilExists(timeout: 5))
        link.tap()
        XCTAssertTrue(element("diagnostics.list", in: app).waitUntilExists(timeout: 5))
    }

    /// `-simulateStorageFailure` (DEBUG only) drives `AppEnvironment.storageWarning` without
    /// actually filling the disk, so this banner is testable at all (spec §95 failure path).
    func testStorageFailureShowsTheBannerOnProjects() {
        let app = launch(extraArguments: ["-simulateStorageFailure"])
        XCTAssertTrue(element("projects.storageWarning", in: app).waitUntilExists(timeout: 10))
        attachScreenshot("storage-warning-banner", of: app)
    }

    /// Task 99 (audit TEST-6): a key the lab refuses (401) and no connection stop the run at its first request,
    /// before the files are counted. The status line says what happened, never "Everything sent": the lab refused the
    /// key, or the send didn't finish.
    func testAKeyTheLabRefusesSaysTheLabDidNotTakeIt() {
        assertARunThatStopsSaysSo(answer: "401", line: "The lab didn't take the last send, so the iPad will try again.")
    }

    /// Review of task 99: a key that may not add, as the lab answers it. The token is handed out (whoami 200), and every
    /// row, file and look is refused with 403, so nothing is marked sent and the run stops.
    func testAKeyTheLabForbidsSaysTheLabDidNotTakeIt() {
        let requests = assertARunThatStopsSaysSo(answer: "403", line: "The lab didn't take the last send, so the iPad will try again.")
        XCTAssertTrue(requests.contains("GET="), "the token was asked for: \(requests)")
        XCTAssertTrue(requests.contains("POST="), "the run got past the token: \(requests)")
    }

    /// The token itself refused with 403: the run stops at its first request.
    func testATokenTheLabForbidsSaysTheLabDidNotTakeIt() {
        let requests = assertARunThatStopsSaysSo(answer: "403-all", line: "The lab didn't take the last send, so the iPad will try again.")
        XCTAssertFalse(requests.contains("POST="), "nothing after the token: \(requests)")
    }

    /// Second review of task 99 (M3): a Submitter key, the likely case on the real lab. Rows and new files go; the
    /// project's file, which the lab already holds, gets 403 for its PUT and 403 for the look, so it stays pending and
    /// the screen never says "Everything sent".
    func testAFileTheLabHoldsStaysPendingForAKeyThatMayOnlyAdd() {
        let app = launch(extraArguments: ["-seedDemoProject", "-uiTestingLabKeyKey", "uitest-not-a-real-key", "-uiTestingLabAnswers", "submitter", "-uiTestingStubShowsSends"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitUntilExists(timeout: 5))
        let expected = "The lab didn't take the last send, so the iPad will try again."
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", expected), on: status, timeout: 30), status.label)
        // Drawn fresh: the room went, the project's file didn't, and the look was asked.
        app.navigationBars.buttons.firstMatch.tap()
        element("projects.settingsButton", in: app).tap()
        let requests = element("settings.syncStubRequests", in: app)
        app.scrollGently(to: requests, in: app)
        XCTAssertTrue(requests.waitUntilExists(timeout: 5))
        XCTAssertTrue(requests.label.contains("PROPFIND="), requests.label)
        let sends = element("settings.syncStubSends", in: app).label
        XCTAssertTrue(sends.hasPrefix("rooms=1 projects=0"), sends)
        XCTAssertNotEqual(status.label, "Everything sent")
    }

    func testNoConnectionSaysTheSendDidNotFinish() {
        assertARunThatStopsSaysSo(answer: "offline", line: "The last send didn't finish, so the iPad will try again.")
    }

    @discardableResult
    private func assertARunThatStopsSaysSo(answer: String, line expected: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let app = launch(extraArguments: ["-seedDemoProject", "-uiTestingLabKeyKey", "uitest-not-a-real-key", "-uiTestingLabAnswers", answer, "-uiTestingStubShowsSends"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitUntilExists(timeout: 5), file: file, line: line)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", expected), on: status, timeout: 20),
                      "\(answer): \(status.label)", file: file, line: line)
        // Drawn fresh: the stub was asked, and nothing was put or appended.
        app.navigationBars.buttons.firstMatch.tap()
        element("projects.settingsButton", in: app).tap()
        let requests = element("settings.syncStubRequests", in: app)
        app.scrollGently(to: requests, in: app)
        XCTAssertTrue(requests.waitUntilExists(timeout: 5), file: file, line: line)
        XCTAssertFalse(requests.label.hasPrefix("requests=0"), "\(answer): the run asked the lab", file: file, line: line)
        XCTAssertEqual(element("settings.syncStubSends", in: app).label, "rooms=0 projects=0 roomRows=0", answer, file: file, line: line)
        return requests.label
    }

    /// Task 81: with a key (a fake one, every request answered by a stub inside the app) the section
    /// has the status line with the last sent line under it, and the two switches off. No Sync now
    /// (the owner, 2026-10-27). Audit TEST-11: with the demo room to send, so "Everything sent" follows a real send,
    /// which the lab's stand-in confirms (its files and rows).
    func testSyncWithAKeyShowsTheStatusAndTheRows() {
        let app = launch(extraArguments: ["-uiTestingLabKeyKey", "uitest-not-a-real-key", "-seedDemoProject", "-uiTestingStubShowsSends"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitUntilExists(timeout: 5))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "Everything sent"), on: status, timeout: 30))
        // Settings drawn again: what the lab's stand-in got.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("projects.settingsButton", in: app).waitUntilExists(timeout: 5))
        element("projects.settingsButton", in: app).tap()
        let sends = element("settings.syncStubSends", in: app)
        app.scrollGently(to: sends, in: app)
        XCTAssertTrue(sends.waitUntilExists(timeout: 5))
        XCTAssertEqual(sends.label, "rooms=1 projects=1 roomRows=1", "the demo room went, its files and its rows")
        XCTAssertFalse(element("settings.syncNow", in: app).exists)
        for identifier in ["settings.syncUseCellular", "settings.syncPause"] {
            let toggle = element(identifier, in: app)
            XCTAssertTrue(toggle.exists, identifier)
            XCTAssertEqual(toggle.value as? String, "0", "\(identifier) is off")
        }
        // Polish pass 2026-11-16: "Everything sent" has no "Nothing sent yet" under it; a send shows its time.
        let lastSent = element("settings.syncLastSent", in: app)
        XCTAssertTrue(lastSent.exists && lastSent.label.hasPrefix("Last sent "), lastSent.exists ? lastSent.label : "no line")
        attachScreenshot("settings-sync", of: app)
    }

    /// Task 87: when the lab refuses the rows, the status line says so and Settings still works.
    func testSyncSaysWhenTheLabDidNotTakeTheLastSend() {
        let app = launch(extraArguments: ["-uiTestingLabKeyKey", "uitest-not-a-real-key", "-uiTestingLabRefusesRows"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitUntilExists(timeout: 5))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "The lab didn't take the last send, so the iPad will try again."), on: status, timeout: 15))
        XCTAssertTrue(element("settings.syncPause", in: app).exists, "Settings still works")
        attachScreenshot("settings-sync-refused", of: app)
    }

    /// The plain store's Projects screen has no banner. In Settings: the Release notes row is in the
    /// first section, on screen without scrolling (task 78), a build without a key says so in the Sync
    /// section and shows no rows (task 81), and the release notes page opens with the newest build
    /// first. (Three tests until build 83, one after the other on one launch.)
    func testNoBannerThenSettingsShowsReleaseNotesAndSyncNotSetUp() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Projects"].waitUntilExists(timeout: 10), "no banner: the Projects screen")
        XCTAssertFalse(element("projects.storageWarning", in: app).exists, "no banner: no storage warning")

        element("projects.settingsButton", in: app).tap()
        let row = element("settings.releaseNotesRow", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "release notes: the row")
        XCTAssertTrue(row.isHittable, "release notes: visible without scrolling")
        XCTAssertTrue(row.label.contains("Release notes"), "release notes: \(row.label)")
        // Task 139: from the store version on, the row says the version people see in the App Store.
        XCTAssertTrue(row.label.contains("Version"), "release notes: \(row.label)")
        attachScreenshot("settings-release-notes-row", of: app)

        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitUntilExists(timeout: 5), "sync: the status line")
        XCTAssertEqual(status.label, "Sync is not set up in this build", "sync: no key in this build")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Sync")).firstMatch.exists, "sync: the section header")
        XCTAssertFalse(element("settings.syncNow", in: app).exists, "sync: no Sync now")
        XCTAssertFalse(element("settings.syncPause", in: app).exists, "sync: no Pause")
        attachScreenshot("settings-sync-not-set-up", of: app)

        row.tap()
        XCTAssertTrue(element("releaseNotes.list", in: app).waitUntilExists(timeout: 5), "release notes: the page")
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'releaseNotes.entry.'"))
        XCTAssertTrue(entries.firstMatch.waitUntilExists(timeout: 5), "release notes: an entry")
        let first = entries.element(boundBy: 0).identifier
        let builds = (0..<entries.count).compactMap { Int(entries.element(boundBy: $0).identifier.replacingOccurrences(of: "releaseNotes.entry.", with: "")) }
        XCTAssertEqual(first, "releaseNotes.entry.\(builds.max() ?? -1)", "release notes: newest first")
        attachScreenshot("release-notes-page", of: app)
    }

    /// Design batch E (review D, L3): the Diagnostics row is always there, with no switch before it. Task b110 (the owner,
    /// 2026-11-18): Diagnostics holds the iPad ID with its Copy button and the version line on top, the facts and System
    /// Status under them, and the parts only a developer uses show after 8 taps on the version line, until the next
    /// launch. System Status opens with every row: the simulator has no camera permission prompt history and no LiDAR,
    /// so at least one row is a warning or a cross, the everyday state of the field-readiness checklist in CI.
    func testDiagnosticsHasTheIPadIDAndShowsTheDeveloperSectionAfterEightTaps() {
        let app = launch()
        openDiagnostics(in: app)
        XCTAssertTrue(app.navigationBars["Diagnostics"].exists, "diagnostics: the title bar")
        let list = element("diagnostics.list", in: app)
        let deviceID = element("settings.deviceID", in: app)
        XCTAssertTrue(deviceID.waitUntilExists(timeout: 5), "the iPad ID is on top")
        XCTAssertTrue(deviceID.label.contains("iPad ID"), deviceID.label)
        XCTAssertTrue(element("settings.deviceIDCopy", in: app).exists, "its Copy button")
        XCTAssertTrue(element("settings.deviceIDFooter", in: app).exists)
        let version = element("diagnostics.version", in: app)
        XCTAssertTrue(version.exists, "the version line")
        XCTAssertTrue(version.label.hasPrefix("PhotographAir "), version.label)
        let statusLink = element("settings.systemStatusLink", in: app)
        app.scrollGently(to: statusLink, in: list, steps: 12)
        XCTAssertTrue(statusLink.exists, "System Status stays for testers and support")
        attachScreenshot("diagnostics-before-the-taps", of: app)
        for hidden in ["diagnostics.developerSection", "settings.loadDemoButton", "settings.hvacAnswersLink", "diagnostics.candidateReasons",
                       "diagnostics.ventsMovedIn", "diagnostics.automaticHVACDetection", "diagnostics.typedPositions"] {
            app.scrollGently(to: element(hidden, in: app), in: list, steps: 3)
            XCTAssertFalse(element(hidden, in: app).exists, "hidden before the taps: \(hidden)")
        }

        app.scrollGently(to: version, in: list, steps: 12)
        for _ in 1...7 { version.tap() }
        XCTAssertFalse(element("diagnostics.developerSection", in: app).waitUntilExists(timeout: 1), "seven taps aren't enough")
        version.tap()
        let developer = element("diagnostics.developerSection", in: app)
        app.scrollGently(to: developer, in: list, steps: 12)
        XCTAssertTrue(developer.waitUntilExists(timeout: 5), "the eighth tap shows it")
        for link in ["settings.loadDemoButton", "diagnostics.candidateReasons", "settings.hvacAnswersLink", "diagnostics.ventsMovedIn"] {
            app.scrollGently(to: element(link, in: app), in: list, steps: 12)
            XCTAssertTrue(element(link, in: app).exists, "developer: \(link)")
        }
        attachScreenshot("diagnostics-after-the-taps", of: app)
        let tryingOut = element("diagnostics.automaticHVACDetection", in: app)
        app.scrollGently(to: tryingOut, in: list, steps: 12)
        XCTAssertTrue(tryingOut.exists, "developer: the feature switches are in Trying out")
        XCTAssertTrue(element("diagnostics.qualitativeAirflow", in: app).exists, "developer: the airflow switch")
        attachScreenshot("diagnostics-trying-out", of: app)

        app.scrollGently(to: statusLink, in: list, steps: 12)
        statusLink.tap()
        XCTAssertTrue(app.navigationBars["System Status"].waitUntilExists(timeout: 5), "system status: the title bar")
        XCTAssertTrue(element("systemStatus.list", in: app).waitUntilExists(timeout: 5), "system status: the list")
        XCTAssertTrue(element("systemStatus.row.lidar", in: app).waitUntilExists(timeout: 5), "system status: the LiDAR row")
        for id in ["lidar", "camera", "sceneReconstruction", "storageAvailable", "storageWritable", "automaticHVAC", "airflow"] {
            XCTAssertTrue(element("systemStatus.row.\(id)", in: app).exists, "system status: missing row \(id)")
        }
        attachScreenshot("system-status", of: app)

        // The next launch hides it again.
        app.terminate()
        app.launch()
        openDiagnostics(in: app)
        XCTAssertTrue(element("settings.deviceID", in: app).waitUntilExists(timeout: 5))
        let again = element("diagnostics.developerSection", in: app)
        app.scrollGently(to: again, in: element("diagnostics.list", in: app), steps: 12)
        XCTAssertFalse(again.exists, "hidden again after a new launch")
    }

    /// Task 131: on a dev copy, Diagnostics' Developer section has the Test Walk switch (off until turned on) with a line
    /// under it, and the last visit score, vent score and test walk lines of the recorder as label and value rows.
    func testDiagnosticsHasTheTestWalkSwitchAndTheLastScores() {
        // Review 1, M9: whatever happens below, the saved switch is off again afterwards, so no later class starts with
        // the walk on.
        addTeardownBlock { @MainActor in self.turnTheTestWalkOff() }
        // No `-diagnostics.testWalk` here: a launch argument would hold the switch where it says.
        let app = launch(extraArguments: ["-uiTestingShowsDeveloper"])
        openDiagnostics(in: app)
        let list = element("diagnostics.list", in: app)
        for label in ["Visit score", "Vent score", "Test walk"] {
            let row = element("diagnostics.lastScore.\(label)", in: app)
            app.scrollGently(to: row, in: list, steps: 12)
            XCTAssertTrue(row.waitUntilExists(timeout: 5), label)
            XCTAssertTrue(row.label.contains(label), row.label)
        }
        attachScreenshot("diagnostics-131-last-scores", of: app)
        let walk = element("diagnostics.testWalk", in: app)
        app.scrollGently(to: walk, in: list, steps: 12)
        XCTAssertTrue(walk.waitUntilExists(timeout: 5), "the switch")
        XCTAssertEqual(walk.label, "Show the Steps")
        XCTAssertTrue(header("Test walk", in: app).exists, "the switch's section has a header")
        // Off until turned on (`TestWalkText.isOnByDefault`, pinned in the package); a run before may have left it on.
        if walk.switchValue == "1" { walk.flipSwitch() }
        XCTAssertEqual(walk.switchValue, "0")
        XCTAssertTrue(app.staticTexts["Shows the steps of a short walk on the CO2 sensor's camera screen, so builds can be compared fairly."].exists,
                      "the line under the switch")
        walk.flipSwitch()
        XCTAssertEqual(walk.switchValue, "1")
        attachScreenshot("diagnostics-131-test-walk-on", of: app)
        // Kept for the next launch.
        app.terminate()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-uiTestingShowsDeveloper"]
        app.launch()
        openDiagnostics(in: app)
        let again = element("diagnostics.testWalk", in: app)
        app.scrollGently(to: again, in: element("diagnostics.list", in: app), steps: 12)
        XCTAssertTrue(again.waitUntilExists(timeout: 5))
        XCTAssertEqual(again.switchValue, "1", "kept across launches")
        app.terminate()
    }

    /// Task 131: the saved Test Walk switch off, through the screen (the app has no other way to set it).
    private func turnTheTestWalkOff() {
        let app = launch(extraArguments: ["-uiTestingShowsDeveloper"])
        openDiagnostics(in: app)
        let walk = element("diagnostics.testWalk", in: app)
        app.scrollGently(to: walk, in: element("diagnostics.list", in: app), steps: 12)
        if walk.waitUntilExists(timeout: 5), walk.switchValue == "1" { walk.flipSwitch() }
        XCTAssertEqual(walk.switchValue, "0", "the walk is off for the next tests")
        app.terminate()
    }

    /// Design batch E (review D, rank 12): Vent types, Research pictures and About, the Diagnostics row at the bottom;
    /// no Developer diagnostics switch, no System Status, no Release Notes. Task b110: no Demo section and no iPad ID
    /// (both in Diagnostics), and Research pictures says the share is a file you send yourself, with "Projects" over the
    /// counts. Then task 71 (review D, L12): Share pictures for research opens the sheet with the projects under
    /// "Projects", the size line, the Share button and the kind line; with no picture the line says so and Share opens
    /// nothing. (Three tests until build 83, one after the other on one launch.)
    func testSettingsHasFourShortSectionsAndSharePicturesSaysThereIsNothingToShare() {
        let app = launch(extraArguments: ["-seedDemoProject"])
        element("projects.settingsButton", in: app).tap()
        // Task 85: from the top down, each row scrolled to where an iPhone needs it.
        XCTAssertTrue(header("About", in: app).waitUntilExists(timeout: 5), "missing section About")
        XCTAssertTrue(app.staticTexts["Nothing goes to the lab from this iPad. Rooms and pictures stay here unless you export or share them."].exists)
        // The version and build come from the build settings (0.1.0 (1) in a debug build), so only the name is pinned.
        let version = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'PhotographAir ' OR value CONTAINS 'PhotographAir '")).firstMatch
        XCTAssertTrue(version.exists, "the version names the app")
        for title in ["Vent types", "Research pictures"] {
            scrollTo(header(title, in: app), in: app)
            XCTAssertTrue(header(title, in: app).exists, "missing section \(title)")
        }
        let line = element("settings.sharePicturesLine", in: app)
        scrollTo(line, in: app)
        XCTAssertEqual(line.label, "Makes a file of your approved pictures to send yourself (by AirDrop or email, for example), separate from the automatic upload to LabKey.")
        let projects = element("settings.picturesProjectsHeader", in: app)
        scrollTo(projects, in: app)
        XCTAssertEqual(projects.label, "Projects")
        let counts = element("settings.pictures.Demo Classroom", in: app)
        scrollTo(counts, in: app)
        XCTAssertTrue(counts.waitUntilExists(timeout: 5), "the picture counts of the project")
        XCTAssertGreaterThan(counts.frame.minY, projects.frame.minY, "the counts are under Projects")
        scrollTo(element("settings.sharePictures", in: app), in: app)
        XCTAssertTrue(element("settings.sharePictures", in: app).exists)
        scrollTo(element("settings.diagnosticsLink", in: app), in: app)
        XCTAssertTrue(element("settings.diagnosticsLink", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(header("Demo", in: app).exists, "no Demo section")
        XCTAssertFalse(element("settings.loadDemoButton", in: app).exists, "Load Demo Project is in Diagnostics")
        XCTAssertFalse(element("settings.deviceID", in: app).exists, "the iPad ID is in Diagnostics")
        XCTAssertFalse(element("settings.developerDiagnosticsToggle", in: app).exists)
        XCTAssertFalse(element("settings.systemStatusLink", in: app).exists)
        XCTAssertFalse(element("settings.hvacAnswersLink", in: app).exists)
        XCTAssertFalse(element("settings.releaseNotesLink", in: app).exists)
        attachScreenshot("settings", of: app)

        let row = element("settings.sharePictures", in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10), "share pictures: the row")
        row.tap()
        XCTAssertTrue(element("sharePictures.shareButton", in: app).waitUntilExists(timeout: 5), "share pictures: the Share button")
        let sizeLine = element("sharePictures.sizeLine", in: app)
        XCTAssertTrue(sizeLine.waitUntilExists(timeout: 10), "share pictures: the size line")
        XCTAssertEqual(element("sharePictures.projectsHeader", in: app).label, "Projects", "share pictures: the list's header")
        let note = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Pictures you've checked and room files")).firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 5), "share pictures: the kind line")
        attachScreenshot("share-pictures", of: app)
        XCTAssertEqual(sizeLine.label, "No pictures to share.", "share pictures: nothing to share")
        // Xcode 27.1 reads a greyed button as enabled, so the test taps it.
        element("sharePictures.shareButton", in: app).tap()
        XCTAssertFalse(app.otherElements["ActivityListView"].waitUntilExists(timeout: 3), "share pictures: no share sheet")
        XCTAssertTrue(element("sharePictures.done", in: app).isHittable, "share pictures: the sheet is still there")
        attachScreenshot("share-pictures-nothing", of: app)
    }
}
