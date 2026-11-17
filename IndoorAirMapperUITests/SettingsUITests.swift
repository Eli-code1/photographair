import XCTest

/// System Status, Diagnostics, and the storage-failure banner (spec §91, §95, §136).
@MainActor
final class SettingsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"] + extraArguments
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

    /// Task 81: with a key (a fake one, every request answered by a stub inside the app) the section
    /// has the status line with the last sent line under it, and the two switches off. No Sync now
    /// (the owner, 2026-10-27). The in-memory store owns no files, so everything is sent once the
    /// device row is in.
    func testSyncWithAKeyShowsTheStatusAndTheRows() {
        let app = launch(extraArguments: ["-uiTestingLabKeyKey", "uitest-not-a-real-key"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitUntilExists(timeout: 5))
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "label == %@", "Everything sent"), on: status, timeout: 15))
        XCTAssertFalse(element("settings.syncNow", in: app).exists)
        for identifier in ["settings.syncUseCellular", "settings.syncPause"] {
            let toggle = element(identifier, in: app)
            XCTAssertTrue(toggle.exists, identifier)
            XCTAssertEqual(toggle.value as? String, "0", "\(identifier) is off")
        }
        // Polish pass 2026-11-16: "Everything sent" has no "Nothing sent yet" under it; a send shows its time.
        let lastSent = element("settings.syncLastSent", in: app)
        XCTAssertTrue(!lastSent.exists || lastSent.label.hasPrefix("Last sent "), lastSent.exists ? lastSent.label : "no line")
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
        XCTAssertTrue(row.label.contains("Build"), "release notes: \(row.label)")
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

    /// Design batch E (review D, L3): the Diagnostics row is always there, with no switch before it.
    /// System Status, the learned answers and the feature switches are in it. System Status opens
    /// with every row: the simulator has no camera permission prompt history and no LiDAR, so at
    /// least one row is a warning or a cross, the everyday state of the field-readiness checklist in
    /// CI. (Three tests until build 83, one after the other on one launch.)
    func testDiagnosticsHoldsWhatLeftSettingsAndSystemStatusListsEveryRow() {
        let app = launch()
        openDiagnostics(in: app)
        XCTAssertTrue(app.navigationBars["Diagnostics"].exists, "diagnostics: the title bar")
        let list = element("diagnostics.list", in: app)
        // Task b85: the count of vents moved into their rooms. Task 85: the Status rows are below the fold of an iPhone.
        for link in ["diagnostics.ventsMovedIn", "settings.systemStatusLink", "settings.hvacAnswersLink"] {
            app.scrollGently(to: element(link, in: app), in: list)
            XCTAssertTrue(element(link, in: app).exists, "diagnostics: \(link)")
        }
        let tryingOut = element("diagnostics.automaticHVACDetection", in: app)
        app.scrollGently(to: tryingOut, in: list, steps: 12)
        XCTAssertTrue(tryingOut.exists, "diagnostics: the feature switches are in Trying out")
        XCTAssertTrue(element("diagnostics.qualitativeAirflow", in: app).exists, "diagnostics: the airflow switch")
        attachScreenshot("diagnostics-trying-out", of: app)

        let statusLink = element("settings.systemStatusLink", in: app)
        app.scrollGently(to: statusLink, in: list, steps: 12)
        statusLink.tap()
        XCTAssertTrue(app.navigationBars["System Status"].waitUntilExists(timeout: 5), "system status: the title bar")
        XCTAssertTrue(element("systemStatus.list", in: app).waitUntilExists(timeout: 5), "system status: the list")
        XCTAssertTrue(element("systemStatus.row.lidar", in: app).waitUntilExists(timeout: 5), "system status: the LiDAR row")
        for id in ["lidar", "camera", "sceneReconstruction", "storageAvailable", "storageWritable", "automaticHVAC", "airflow"] {
            XCTAssertTrue(element("systemStatus.row.\(id)", in: app).exists, "system status: missing row \(id)")
        }
        attachScreenshot("system-status", of: app)
    }

    /// Design batch E (review D, rank 12): Vent types, Research pictures, Demo and About, the
    /// Diagnostics row at the bottom; no Developer diagnostics switch, no System Status, no Release Notes.
    /// Then task 71 (review D, L12): Share pictures for research opens the sheet with the projects,
    /// the size line, the Share button and the kind line; with no picture the line says so and Share
    /// opens nothing. (Three tests until build 83, one after the other on one launch.)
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
        let counts = element("settings.pictures.Demo Classroom", in: app)
        scrollTo(counts, in: app)
        XCTAssertTrue(counts.waitUntilExists(timeout: 5), "the picture counts of the project")
        scrollTo(element("settings.sharePictures", in: app), in: app)
        XCTAssertTrue(element("settings.sharePictures", in: app).exists)
        scrollTo(header("Demo", in: app), in: app)
        XCTAssertTrue(header("Demo", in: app).exists, "missing section Demo")
        scrollTo(element("settings.diagnosticsLink", in: app), in: app)
        XCTAssertTrue(element("settings.diagnosticsLink", in: app).waitUntilExists(timeout: 5))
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
        let line = element("sharePictures.sizeLine", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10), "share pictures: the size line")
        let note = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Pictures you've checked and room files")).firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 5), "share pictures: the kind line")
        attachScreenshot("share-pictures", of: app)
        XCTAssertEqual(line.label, "No pictures to share.", "share pictures: nothing to share")
        // Xcode 27.1 reads a greyed button as enabled, so the test taps it.
        element("sharePictures.shareButton", in: app).tap()
        XCTAssertFalse(app.otherElements["ActivityListView"].waitUntilExists(timeout: 3), "share pictures: no share sheet")
        XCTAssertTrue(element("sharePictures.done", in: app).isHittable, "share pictures: the sheet is still there")
        attachScreenshot("share-pictures-nothing", of: app)
    }
}
