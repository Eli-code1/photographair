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

    /// Kept in the result bundle so each screen can be checked by eye after a run.
    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSystemStatusOpensAndShowsTheLiDARRow() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        element("settings.systemStatusLink", in: app).tap()
        XCTAssertTrue(app.navigationBars["System Status"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("systemStatus.row.lidar", in: app).waitForExistence(timeout: 5))
        attachScreenshot("system-status", of: app)
    }

    /// The simulator has no camera permission prompt history and no LiDAR, so at least one row is
    /// a warning or a cross: this is the everyday state of the field-readiness checklist in CI.
    func testSystemStatusListsEveryRow() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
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
        XCTAssertTrue(app.navigationBars["Indoor Air Mapper"].waitForExistence(timeout: 10))
        XCTAssertFalse(element("projects.storageWarning", in: app).exists)
    }

    /// The UI test bundle only ever runs against a Debug build, so Diagnostics is reachable without
    /// touching the "Developer diagnostics" toggle first.
    func testDiagnosticsIsReachableInDebug() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let diagnosticsLink = element("settings.diagnosticsLink", in: app)
        XCTAssertTrue(diagnosticsLink.waitForExistence(timeout: 5))
        diagnosticsLink.tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("diagnostics.list", in: app).exists)
        attachScreenshot("diagnostics", of: app)
    }

    func testDeveloperDiagnosticsToggleExistsInSettings() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        XCTAssertTrue(element("settings.developerDiagnosticsToggle", in: app).waitForExistence(timeout: 5))
    }

    /// Task 71: Diagnostics > Share pictures for research opens the sheet with the projects, the size
    /// line, the Share button and the kind line. The screenshot also goes to SHARE_PICTURES_SCREENSHOT_DIR
    /// when it is set.
    func testSharePicturesSheetOpens() {
        let app = launch(extraArguments: ["-seedDemoProject"])
        element("projects.settingsButton", in: app).tap()
        let diagnosticsLink = element("settings.diagnosticsLink", in: app)
        XCTAssertTrue(diagnosticsLink.waitForExistence(timeout: 5))
        diagnosticsLink.tap()
        let row = element("diagnostics.sharePictures", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(element("sharePictures.shareButton", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("sharePictures.sizeLine", in: app).exists)
        XCTAssertTrue(app.staticTexts["Pictures and room files only. No notes, names of people, or project notes are included."].exists)
        attachScreenshot("share-pictures", of: app)
        if let directory = ProcessInfo.processInfo.environment["SHARE_PICTURES_SCREENSHOT_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("share-pictures.png"))
        }
    }

    /// Task 69: Settings > About > Release Notes lists the builds, newest first. The screenshot also
    /// goes to RELEASE_NOTES_SCREENSHOT_DIR when it is set.
    func testReleaseNotesListsTheBuildsNewestFirst() {
        let app = launch()
        element("projects.settingsButton", in: app).tap()
        let link = element("settings.releaseNotesLink", in: app)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.navigationBars["Release Notes"].waitForExistence(timeout: 5))
        // The newest build's header is first; its number changes at every build, so it is not pinned.
        let newest = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Build '")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        XCTAssertTrue(newest.label.contains("October 2026:"), newest.label)
        attachScreenshot("release-notes", of: app)
        if let directory = ProcessInfo.processInfo.environment["RELEASE_NOTES_SCREENSHOT_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("release-notes.png"))
        }
    }
}
