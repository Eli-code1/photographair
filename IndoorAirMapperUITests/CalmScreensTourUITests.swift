import XCTest

/// Task 35: a picture of every main screen with the demo room, in portrait and in landscape, into
/// TOUR_SCREENSHOT_DIR (upright). The tour only looks; the checks of each screen's first view are
/// in CalmScreensUITests. Taps that open details are made only when the detail button exists, so
/// the same tour runs on the screens before and after the change.
@MainActor
final class CalmScreensTourUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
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
        if let directory = ProcessInfo.processInfo.environment["TOUR_SCREENSHOT_DIR"] ?? ProcessInfo.processInfo.environment["SUGGESTION_SCREENSHOT_DIR"],
           let png = ScreenPixels(screenshot)?.image.pngData() {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    /// True when the pictures are wanted (a tour run sets TOUR_SCREENSHOT_DIR or SUGGESTION_SCREENSHOT_DIR).
    private var picturesWanted: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["TOUR_SCREENSHOT_DIR"] != nil || environment["SUGGESTION_SCREENSHOT_DIR"] != nil
    }

    /// Portrait, then landscape, then back. The tour checks nothing on its side, so a run without a
    /// picture folder (the full suite) takes the portrait picture at once and skips the turn and
    /// the pauses that only make the pictures sharp.
    private func capture(_ name: String) {
        guard picturesWanted else {
            save("\(name)-portrait")
            return
        }
        sleep(1)
        save("\(name)-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        save("\(name)-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
    }

    private func launch(_ arguments: [String] = ["-uiTestingInMemoryStore", "-seedDemoProject"]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func openRoom(_ name: String = "Classroom 101", in app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.\(name)", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
    }

    private func openReview(in app: XCUIApplication) {
        openRoom(in: app)
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
    }

    private func tapIfPresent(_ identifier: String, in app: XCUIApplication) {
        let button = element(identifier, in: app)
        if button.waitUntilExists(timeout: 2), button.isHittable { button.tap() }
    }

    // MARK: Tour

    func testRoomScreen() {
        let app = launch()
        openRoom(in: app)
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 10))
        capture("room")
    }

    func testScanCompletion() {
        let app = launch(["-uiTestingInMemoryStore", "-scanCompleteHarness"])
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 10))
        capture("scan-complete")
    }

    func testAnnotationForms() {
        let app = launch(["-annotateFormHarness"])
        for (button, field, name) in [
            ("harness.samplerForm", "annotate.sampler.samplerID", "annotate-sampler-form"),
            ("harness.hvacForm", "annotate.hvac.notes", "annotate-hvac-form"),
            ("harness.photoForm", "annotate.photo.note", "annotate-photo-form"),
        ] {
            let open = element(button, in: app)
            XCTAssertTrue(open.waitUntilExists(timeout: 15))
            open.tap()
            // Design D (review D, rank 8): every form is short enough that its last field is on
            // the first view, the vent form too (the size and the direction are folded).
            let target = element(field, in: app)
            XCTAssertTrue(target.waitUntilExists(timeout: 5), field)
            XCTAssertTrue(target.isHittable, "\(field) is visible without scrolling")
            capture(name)
            element("annotate.form.cancel", in: app).tap()
            sleep(1)
        }
    }

    func testVentCandidates() {
        let app = launch(["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates"])
        openRoom("HVAC Candidate Test Room", in: app)
        element("room.hvacCandidatesButton", in: app).tap()
        let confirm = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hvacReview.confirm.")).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 10))
        capture("vent-candidates")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitUntilExists(timeout: 5))
        capture("vent-confirm-sheet")
    }

    func testReviewTabsAndInspectors() {
        let app = launch()
        openReview(in: app)
        capture("review-room-tab")
        element("review.segment.Samplers", in: app).tap()
        capture("review-samplers-tab")
        element("review.segment.Vents", in: app).tap()
        capture("review-hvac-tab")

        // Inspectors: a sampler, a vent, a door.
        element("review.segment.Samplers", in: app).tap()
        element("review.samplerRow.AE-104", in: app).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        capture("inspector-sampler")
        element("review.inspector.done", in: app).tap()
        element("review.segment.Vents", in: app).tap()
        element("review.hvacRow", in: app).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        capture("inspector-vent")
        element("review.inspector.done", in: app).tap()
        element("review.segment.Room", in: app).tap()
        let door = element("review.openingRow.Door 1", in: app)
        let panel = element("review.roomPanel", in: app)
        for _ in 0..<5 {
            guard !(door.exists && door.isHittable) else { break }
            panel.swipeUp()
        }
        door.tap()
        XCTAssertTrue(element("opening.inspector", in: app).waitUntilExists(timeout: 5))
        capture("inspector-door")
    }

    func testSuggestionsAndWhyHere() {
        let app = launch()
        openReview(in: app)
        element("review.segment.Samplers", in: app).tap()
        element("review.suggest", in: app).tap()
        app.buttons["Apollo"].tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitUntilExists(timeout: 20))
        capture("suggestion-panel")
        if element("review.suggestion.details.0", in: app).exists {
            app.openDetails("review.suggestion.details.0")
            capture("suggestion-details")
        }
        let why = element("review.suggestion.why.0", in: app)
        app.scrollAboveUseBar(why, in: element("review.suggestion.panel", in: app))
        // After turning the iPad the list settles first; one more tap if the first came too early.
        sleep(1)
        why.tap()
        if !element("review.why", in: app).waitUntilExists(timeout: 5), why.isHittable { why.tap() }
        XCTAssertTrue(element("review.why", in: app).waitUntilExists(timeout: 5))
        capture("why-here")
    }

    func testAirflowPanelAndLegend() {
        let app = launch()
        openReview(in: app)
        element("review.segment.Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5))
        toggle.flipSwitch()
        let shown = element("review.airflowLegend", in: app).waitUntilExists(timeout: 15)
        capture("airflow")
        XCTAssertTrue(shown, "the legend after the switch (switch \(String(describing: toggle.value)), frame \(toggle.frame))")
    }

    func testExportAndChecklist() {
        let app = launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        element("project.exportButton", in: app).tap()
        let start = element("export.startButton", in: app)
        XCTAssertTrue(start.waitUntilExists(timeout: 10))
        capture("export")
        start.tap()
        XCTAssertTrue(element("export.shareButton", in: app).waitUntilExists(timeout: 60))
        capture("export-checklist")
    }

    func testSettingsAndLearnedAnswers() {
        let app = launch(["-uiTestingInMemoryStore", "-seedDemoProject", "-uiTestingShowsDeveloper"])
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitUntilExists(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitUntilExists(timeout: 5))
        capture("settings")
        // Design batch E: the learned answers are in Settings, Diagnostics.
        app.openDiagnosticsFromSettings()
        XCTAssertTrue(app.developerRow("settings.hvacAnswersLink").waitUntilExists(timeout: 5))
        element("settings.hvacAnswersLink", in: app).tap()
        sleep(1)
        capture("learned-answers")
    }
}
