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
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(element("diagnostics.list", in: app).waitForExistence(timeout: 5))
    }

    /// Task 78: the Release notes row is in the first section, on screen without scrolling, and opens
    /// the page with the newest build first. Screenshots go to DESIGN_E_SCREENSHOT_DIR when set.
    func testReleaseNotesRowIsVisibleAndOpensTheNewestEntry() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let row = element("settings.releaseNotesRow", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.isHittable, "visible without scrolling")
        XCTAssertTrue(row.label.contains("Release notes"))
        XCTAssertTrue(row.label.contains("Build"))
        attachScreenshot("settings-release-notes-row", of: app)
        row.tap()
        XCTAssertTrue(element("releaseNotes.list", in: app).waitForExistence(timeout: 5))
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'releaseNotes.entry.'"))
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 5))
        let first = entries.element(boundBy: 0).identifier
        let builds = (0..<entries.count).compactMap { Int(entries.element(boundBy: $0).identifier.replacingOccurrences(of: "releaseNotes.entry.", with: "")) }
        XCTAssertEqual(first, "releaseNotes.entry.\(builds.max() ?? -1)", "newest first")
        attachScreenshot("release-notes-page", of: app)
    }

    func testSystemStatusOpensAndShowsTheLiDARRow() {
        let app = launch()
        openDiagnostics(in: app)
        element("settings.systemStatusLink", in: app).tap()
        XCTAssertTrue(app.navigationBars["System Status"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("systemStatus.row.lidar", in: app).waitForExistence(timeout: 5))
        attachScreenshot("system-status", of: app)
    }

    /// The simulator has no camera permission prompt history and no LiDAR, so at least one row is
    /// a warning or a cross: this is the everyday state of the field-readiness checklist in CI.
    func testSystemStatusListsEveryRow() {
        let app = launch()
        openDiagnostics(in: app)
        element("settings.systemStatusLink", in: app).tap()
        XCTAssertTrue(element("systemStatus.list", in: app).waitForExistence(timeout: 5))
        for id in ["lidar", "camera", "sceneReconstruction", "storageAvailable", "storageWritable", "automaticHVAC", "airflow"] {
            XCTAssertTrue(element("systemStatus.row.\(id)", in: app).exists, "missing row \(id)")
        }
    }

    /// `-simulateStorageFailure` (DEBUG only) drives `AppEnvironment.storageWarning` without
    /// actually filling the disk, so this banner is testable at all (spec §95 failure path).
    func testStorageFailureShowsTheBannerOnProjects() {
        let app = launch(extraArguments: ["-simulateStorageFailure"])
        XCTAssertTrue(element("projects.storageWarning", in: app).waitForExistence(timeout: 10))
        attachScreenshot("storage-warning-banner", of: app)
    }

    func testNoStorageFailureMeansNoBanner() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Projects"].waitForExistence(timeout: 10))
        XCTAssertFalse(element("projects.storageWarning", in: app).exists)
    }

    /// Design batch E (review D, L3): the Diagnostics row is always there, with no switch before it.
    /// System Status, the learned answers and the feature switches are in it.
    func testDiagnosticsIsTheLastRowAndHoldsWhatLeftSettings() {
        let app = launch()
        openDiagnostics(in: app)
        XCTAssertTrue(app.navigationBars["Diagnostics"].exists)
        let list = element("diagnostics.list", in: app)
        // Task 85: the Status rows are below the fold of an iPhone.
        for link in ["settings.systemStatusLink", "settings.hvacAnswersLink"] {
            app.scrollGently(to: element(link, in: app), in: list)
            XCTAssertTrue(element(link, in: app).exists, link)
        }
        let tryingOut = element("diagnostics.automaticHVACDetection", in: app)
        app.scrollGently(to: tryingOut, in: list, steps: 12)
        XCTAssertTrue(tryingOut.exists, "the feature switches are in Trying out")
        XCTAssertTrue(element("diagnostics.qualitativeAirflow", in: app).exists)
        attachScreenshot("diagnostics-trying-out", of: app)
    }

    /// Design batch E (review D, rank 12): Vent types, Research pictures, Demo and About, the
    /// Diagnostics row at the bottom; no Developer diagnostics switch, no System Status, no Release Notes.
    func testSettingsHasFourShortSections() {
        let app = launch(extraArguments: ["-seedDemoProject"])
        element("projects.settingsButton", in: app).tap()
        // Task 85: from the top down, each row scrolled to where an iPhone needs it.
        XCTAssertTrue(header("About", in: app).waitForExistence(timeout: 5), "missing section About")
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
        XCTAssertTrue(counts.waitForExistence(timeout: 5), "the picture counts of the project")
        scrollTo(element("settings.sharePictures", in: app), in: app)
        XCTAssertTrue(element("settings.sharePictures", in: app).exists)
        scrollTo(header("Demo", in: app), in: app)
        XCTAssertTrue(header("Demo", in: app).exists, "missing section Demo")
        scrollTo(element("settings.diagnosticsLink", in: app), in: app)
        XCTAssertTrue(element("settings.diagnosticsLink", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("settings.developerDiagnosticsToggle", in: app).exists)
        XCTAssertFalse(element("settings.systemStatusLink", in: app).exists)
        XCTAssertFalse(element("settings.hvacAnswersLink", in: app).exists)
        XCTAssertFalse(element("settings.releaseNotesLink", in: app).exists)
        attachScreenshot("settings", of: app)
    }

    /// Task 81: a build without a key says so in the Sync section and shows no rows.
    func testSyncSaysItIsNotSetUpWithoutAKey() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.label, "Sync is not set up in this build")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Sync")).firstMatch.exists, "the section header")
        XCTAssertFalse(element("settings.syncNow", in: app).exists)
        XCTAssertFalse(element("settings.syncPause", in: app).exists)
        attachScreenshot("settings-sync-not-set-up", of: app)
    }

    /// Task 81: with a key (a fake one, every request answered by a stub inside the app) the section
    /// has the status line with the last sent line under it, and the two switches off. No Sync now
    /// (the owner, 2026-10-27). The in-memory store owns no files, so everything is sent once the
    /// device row is in.
    func testSyncWithAKeyShowsTheStatusAndTheRows() {
        let app = launch(extraArguments: ["-uiTestingLabKeyKey", "uitest-not-a-real-key"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == %@", "Everything sent"), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        XCTAssertFalse(element("settings.syncNow", in: app).exists)
        for identifier in ["settings.syncUseCellular", "settings.syncPause"] {
            let toggle = element(identifier, in: app)
            XCTAssertTrue(toggle.exists, identifier)
            XCTAssertEqual(toggle.value as? String, "0", "\(identifier) is off")
        }
        let lastSent = element("settings.syncLastSent", in: app).label
        XCTAssertTrue(lastSent.hasPrefix("Last sent ") || lastSent == "Nothing sent yet", lastSent)
        attachScreenshot("settings-sync", of: app)
    }

    /// Task 87: when the lab refuses the rows, the status line says so and Settings still works.
    func testSyncSaysWhenTheLabDidNotTakeTheLastSend() {
        let app = launch(extraArguments: ["-uiTestingLabKeyKey", "uitest-not-a-real-key", "-uiTestingLabRefusesRows"])
        element("projects.settingsButton", in: app).tap()
        let status = element("settings.syncStatus", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == %@", "The lab didn't take the last send. It tries again."), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(element("settings.syncPause", in: app).exists, "Settings still works")
        attachScreenshot("settings-sync-refused", of: app)
    }

    /// Task 71, design batch E (review D, L12): Settings, Research pictures, Share pictures for research
    /// opens the sheet with the projects, the size line, the Share button and the kind line.
    func testSharePicturesSheetOpens() {
        let app = launch(extraArguments: ["-seedDemoProject"])
        element("projects.settingsButton", in: app).tap()
        let row = element("settings.sharePictures", in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(element("sharePictures.shareButton", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("sharePictures.sizeLine", in: app).waitForExistence(timeout: 10))
        let note = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Pictures you've checked and room files")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        attachScreenshot("share-pictures", of: app)
    }

    /// No file without a picture: the line says so, and Share opens nothing.
    func testSharePicturesSaysSoWhenThereIsNothingToShare() {
        let app = launch(extraArguments: ["-seedDemoProject"])
        element("projects.settingsButton", in: app).tap()
        let row = element("settings.sharePictures", in: app)
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let line = element("sharePictures.sizeLine", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.label, "There are no pictures to share.")
        // Xcode 27.1 reads a greyed button as enabled, so the test taps it.
        element("sharePictures.shareButton", in: app).tap()
        XCTAssertFalse(app.otherElements["ActivityListView"].waitForExistence(timeout: 3), "no share sheet")
        XCTAssertTrue(element("sharePictures.done", in: app).isHittable, "the sheet is still there")
        attachScreenshot("share-pictures-nothing", of: app)
    }
}
