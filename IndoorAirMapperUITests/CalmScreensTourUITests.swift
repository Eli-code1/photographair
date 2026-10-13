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

    /// Portrait, then landscape, then back.
    private func capture(_ name: String) {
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
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.\(name)", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
    }

    private func openReview(in app: XCUIApplication) {
        openRoom(in: app)
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
    }

    private func tapIfPresent(_ identifier: String, in app: XCUIApplication) {
        let button = element(identifier, in: app)
        if button.waitForExistence(timeout: 2), button.isHittable { button.tap() }
    }

    // MARK: Tour

    func testRoomScreen() {
        let app = launch()
        openRoom(in: app)
        XCTAssertTrue(element("room.reviewButton", in: app).waitForExistence(timeout: 10))
        capture("room")
    }

    func testScanCompletion() {
        let app = launch(["-uiTestingInMemoryStore", "-scanCompleteHarness"])
        XCTAssertTrue(element("scan.completeTitle", in: app).waitForExistence(timeout: 10))
        capture("scan-complete")
    }

    func testAnnotationForms() {
        let app = launch(["-annotateFormHarness"])
        for (button, field, name) in [
            ("harness.samplerForm", "annotate.sampler.samplerID", "annotate-sampler-form"),
            ("harness.hvacForm", "annotate.hvac.notes", "annotate-hvac-form"),
            ("harness.referencePointForm", "annotate.referencePoint.label", "annotate-reference-point-form"),
            ("harness.photoForm", "annotate.photo.note", "annotate-photo-form"),
        ] {
            let open = element(button, in: app)
            XCTAssertTrue(open.waitForExistence(timeout: 15))
            open.tap()
            // Design A: the vent form is taller than the sheet since task 66 (the type question
            // and the size): its Notes field is found by scrolling, the picture is taken at the top.
            let target = element(field, in: app)
            if !target.waitForExistence(timeout: 5) {
                capture(name)
                for _ in 0..<4 where !target.exists { app.swipeUp() }
                XCTAssertTrue(target.waitForExistence(timeout: 5), field)
            } else {
                capture(name)
            }
            element("annotate.form.cancel", in: app).tap()
            sleep(1)
        }
    }

    func testVentCandidates() {
        let app = launch(["-uiTestingInMemoryStore", "-seedDemoProject", "-seedHVACCandidates"])
        openRoom("HVAC Candidate Test Room", in: app)
        element("room.hvacCandidatesButton", in: app).tap()
        let confirm = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "hvacReview.confirm.")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        capture("vent-candidates")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Does air come out of it, or go in?"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(element("review.inspector", in: app).waitForExistence(timeout: 5))
        capture("inspector-sampler")
        element("review.inspector.done", in: app).tap()
        element("review.segment.Vents", in: app).tap()
        element("review.hvacRow", in: app).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitForExistence(timeout: 5))
        capture("inspector-vent")
        element("review.inspector.done", in: app).tap()
        element("review.segment.Room", in: app).tap()
        let door = element("review.openingRow.Door 1", in: app)
        let panel = element("review.roomPanel", in: app)
        app.openDetails("review.room.openingsGroup", scrolling: panel)
        for _ in 0..<5 where !(door.exists && door.isHittable) { panel.swipeUp() }
        door.tap()
        XCTAssertTrue(element("opening.inspector", in: app).waitForExistence(timeout: 5))
        capture("inspector-door")
    }

    func testSuggestionsAndWhyHere() {
        let app = launch()
        openReview(in: app)
        element("review.segment.Samplers", in: app).tap()
        element("review.suggest", in: app).tap()
        app.buttons["Apollo"].tap()
        XCTAssertTrue(element("review.suggestion.row.0", in: app).waitForExistence(timeout: 20))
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
        if !element("review.why", in: app).waitForExistence(timeout: 5), why.isHittable { why.tap() }
        XCTAssertTrue(element("review.why", in: app).waitForExistence(timeout: 5))
        capture("why-here")
    }

    func testAirflowPanelAndLegend() {
        let app = launch()
        openReview(in: app)
        element("review.segment.Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let disclaimer = app.alerts["ESTIMATED AIR MOVEMENT"]
        if disclaimer.waitForExistence(timeout: 5) { disclaimer.buttons["Continue"].firstMatch.tap() }
        XCTAssertTrue(element("review.airflowLegend", in: app).waitForExistence(timeout: 15))
        capture("airflow")
    }

    func testExportAndChecklist() {
        let app = launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        element("project.exportButton", in: app).tap()
        let start = element("export.startButton", in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        capture("export")
        start.tap()
        XCTAssertTrue(element("export.shareButton", in: app).waitForExistence(timeout: 60))
        capture("export-checklist")
    }

    func testSettingsAndLearnedAnswers() {
        let app = launch()
        let settings = element("projects.settingsButton", in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(element("settings.diagnosticsLink", in: app).waitForExistence(timeout: 5))
        capture("settings")
        // Design batch E: the learned answers are in Settings, Diagnostics.
        element("settings.diagnosticsLink", in: app).tap()
        XCTAssertTrue(element("settings.hvacAnswersLink", in: app).waitForExistence(timeout: 5))
        element("settings.hvacAnswersLink", in: app).tap()
        sleep(1)
        capture("learned-answers")
    }
}
