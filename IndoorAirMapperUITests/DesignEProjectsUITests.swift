import XCTest

/// Design batch E (review D, ranks 13 and 14): the projects screen, the project screen and the
/// Export screen. The simulator has no LiDAR, so the quiet no-scanner line shows. The screenshots
/// also go to DESIGN_E_SCREENSHOT_DIR when it is set.
@MainActor
final class DesignEProjectsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(demo: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore"] + (demo ? ["-seedDemoProject"] : [])
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func shot(_ name: String, of app: XCUIApplication) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["DESIGN_E_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// A1, A2, A3: "Projects" as the title, no second header, one quiet line with its link.
    func testTheProjectsScreenHasOneTitleAndAQuietLine() {
        let app = launch()
        XCTAssertTrue(element("projects.card.Demo Classroom", in: app).waitUntilExists(timeout: 10))
        XCTAssertTrue(app.navigationBars["Projects"].exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Projects'")).count <= 1, true, "a second Projects header")
        let line = element("projects.noScanner.line", in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 5))
        XCTAssertEqual(line.label, "This iPad can't scan rooms, but you can still review rooms in 3D and export.")
        XCTAssertFalse(app.staticTexts["PhotographAir needs an iPad with a LiDAR scanner."].exists, "the old yellow box")
        shot("projects", of: app)
        element("projects.noScanner.detailsButton", in: app).tap()
        XCTAssertTrue(element("projects.noScanner.details", in: app).waitUntilExists(timeout: 5))
        shot("projects-which-ipads", of: app)
    }

    /// Task 123 (the owner, 2026-11-27): a project worked on over several days shows them all, on the projects list and
    /// on the project screen. The demo's typed date is 3 days back and its room is from today, so VoiceOver reads
    /// "<month> <day> to <day>, <year>" and never a long dash.
    func testAProjectWorkedOnOverSeveralDaysShowsThemAll() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedProjectDateDaysEarlier"]
        app.launch()
        let today = Date()
        let earlier = Calendar.current.date(byAdding: .day, value: -3, to: today)!
        let english = Locale(identifier: "en_US")
        let year = today.formatted(Date.FormatStyle(locale: english).year())
        let thisMonth = today.formatted(Date.FormatStyle(locale: english).month(.wide))
        let firstMonth = earlier.formatted(Date.FormatStyle(locale: english).month(.wide))
        let firstDay = earlier.formatted(Date.FormatStyle(locale: english).day())
        let lastDay = today.formatted(Date.FormatStyle(locale: english).day())
        let firstYear = earlier.formatted(Date.FormatStyle(locale: english).year())
        let start = firstYear == year ? "\(firstMonth) \(firstDay) to " : "\(firstMonth) \(firstDay), \(firstYear) to "

        func check(_ label: String, where place: String) {
            XCTAssertTrue(label.contains(start), "\(place): \(label)")
            XCTAssertTrue(label.contains(lastDay) && label.contains(year) && label.contains(thisMonth), "\(place): \(label)")
            XCTAssertFalse(label.contains("\u{2014}") || label.contains("\u{2013}"), "\(place): a long dash in \(label)")
        }

        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        check(card.label, where: "the projects list")
        shot("projects-days", of: app)
        card.tap()
        let summary = element("project.summary", in: app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 5))
        check(summary.label, where: "the project screen")
        shot("project-days", of: app)
    }

    /// The owner, 2026-11-02: the date on New Project looked a different font and out of place.
    func testTheNewProjectFormShowsItsDate() {
        let app = launch()
        element("projects.newProjectButton", in: app).tap()
        XCTAssertTrue(element("newProject.nameField", in: app).waitUntilExists(timeout: 5))
        let row = element("newProject.dateRow", in: app)
        XCTAssertTrue(row.exists)
        XCTAssertFalse(element("newProject.calendar", in: app).exists, "the calendar waits for a tap")
        shot("new-project", of: app)
        row.tap()
        XCTAssertTrue(element("newProject.calendar", in: app).waitUntilExists(timeout: 5))
        shot("new-project-calendar", of: app)
    }

    /// K1 to K3: one list of three choices, the standard Back, "Checked" after the export. Then, back
    /// on the project screen, D2 to D8: two-line rows, no View Room, a bordered Scan Room, Add Room
    /// and Export in the toolbar, the New Room name with its example as the placeholder. (Two tests
    /// until build 83; the export goes first so it exports the demo project as it was.)
    func testExportIsOneListOfThreeChoicesAndTheProjectScreenHasTwoLineRows() {
        let app = launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let export = element("project.exportButton", in: app)
        XCTAssertTrue(export.waitUntilExists(timeout: 5))
        export.tap()
        XCTAssertTrue(app.navigationBars["Export"].waitUntilExists(timeout: 5))
        for text in ["Project Files", "3D Models Only", "3D Models With Samplers and Vents",
                     "Everything, as one ZIP file for the researchers", "One .usdz file per room, the room only",
                     "One .usdz file per room, with what was placed"] {
            XCTAssertTrue(app.staticTexts[text].exists, "missing \(text)")
        }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Demo Classroom: '")).firstMatch.exists, "the summary names the project")
        XCTAssertFalse(app.buttons["Close"].exists, "the standard Back, not Close")
        shot("export", of: app)
        element("export.startButton", in: app).tap()
        let summary = element("export.checklist.summary", in: app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 20))
        XCTAssertTrue(summary.label.hasPrefix("Checked"), summary.label)
        XCTAssertFalse(app.staticTexts["Validation"].exists)
        shot("export-done", of: app)

        // Back on the project screen.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("project.viewRoom.Classroom 101", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(app.staticTexts["Scanned, 2 samplers, 3 vents"].exists || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Scanned, '")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["View Room"].exists)
        XCTAssertFalse(app.staticTexts["Scan Another Room"].exists)
        XCTAssertTrue(app.navigationBars.buttons["project.addRoomButton"].exists || element("project.addRoomButton", in: app).exists)
        XCTAssertTrue(element("project.exportButton", in: app).exists)
        element("project.addRoomButton", in: app).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitUntilExists(timeout: 5))
        XCTAssertEqual(field.placeholderValue, "Room 214")
        field.typeText("Room 102")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars["Room 102"].waitUntilExists(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let scan = element("project.scanRoom.Room 102", in: app)
        XCTAssertTrue(scan.waitUntilExists(timeout: 5), "an unscanned room offers Scan Room")
        XCTAssertTrue(app.staticTexts["Not scanned yet"].exists)
        shot("project", of: app)
    }
}
