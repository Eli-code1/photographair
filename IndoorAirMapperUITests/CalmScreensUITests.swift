import XCTest

/// Task 35: each changed screen's first view holds no more than the rule allows, and its details
/// open with one tap. Task 85: each screen is saved to CALM_SCREENS_SCREENSHOT_DIR when it is set
/// (TEST_RUNNER_ in front of it on the xcodebuild side), for a look at the iPhone's layout.
@MainActor
final class CalmScreensUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func save(_ name: String, of app: XCUIApplication) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["CALM_SCREENS_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func text(_ contains: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", contains)).firstMatch
    }

    private func openReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
        return app
    }

    /// Design D (review D, J7): the Room tab is one plain list with the values showing.
    func testTheRoomTabIsOnePlainListWithTheValuesShowing() {
        let app = openReview()
        XCTAssertTrue(element("review.room.sizeLine", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("review.room.sizeLine", in: app).label.contains("8.00 m"), element("review.room.sizeLine", in: app).label)
        XCTAssertTrue(text("Floor area", in: app).exists)
        XCTAssertTrue(text("Volume", in: app).exists)
        XCTAssertFalse(element("review.samplerCount", in: app).exists, "the counts are the other tabs")
        XCTAssertFalse(element("review.room.countsGroup", in: app).exists)
        XCTAssertFalse(element("review.room.sizeGroup", in: app).exists, "no closed boxes")
        save("calm-review-room", of: app)
    }

    func testTheSamplerInspectorShowsFourThingsAndTheRestUnderDetails() {
        let app = openReview()
        element("review.segment.Samplers", in: app).tap()
        let samplerRow = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(samplerRow.waitForExistence(timeout: 10), "the Samplers panel lists AE-104")
        samplerRow.tap()
        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        XCTAssertTrue(text("Height above floor", in: app).exists)
        XCTAssertTrue(text("Stands", in: app).exists)
        XCTAssertFalse(text("Nearest supply", in: app).exists, "The distances are details")
        app.openDetails("review.inspector.details", scrolling: inspector)
        let nearest = text("Nearest supply", in: app)
        app.scrollGently(to: nearest, in: inspector)
        XCTAssertTrue(nearest.waitForExistence(timeout: 5))
        save("calm-review-inspector-details", of: app)
    }

    /// Design batch C: one line per spot and "Why here?", no Details fold and no disclaimer.
    func testASuggestionShowsItsLabelOneLineAndWhyHere() {
        let app = openReview()
        element("review.segment.Samplers", in: app).tap()
        element("review.suggest", in: app).tap()
        app.buttons["Apollo"].tap()
        let row = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(element("review.suggestion.why.0", in: app).exists, "Why here? on the first view")
        XCTAssertFalse(element("review.suggestion.details.0", in: app).exists, "No Details fold")
        XCTAssertFalse(element("review.suggestion.notKnownGroup", in: app).exists, "No fold of what the app did not know")
        XCTAssertFalse(element("review.suggestion.note", in: app).exists, "No disclaimer (J23)")
        XCTAssertFalse(app.staticTexts["A suggestion, not a measurement. You decide."].exists)
        XCTAssertFalse(element("review.suggestion.about", in: app).exists, "No About sheet (J27)")
        save("calm-review-suggestions", of: app)
    }

    func testTheAirflowLegendStartsFolded() {
        let app = openReview()
        element("review.segment.Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let legend = element("review.airflowLegend", in: app)
        XCTAssertTrue(legend.waitForExistence(timeout: 15))
        XCTAssertTrue(legend.label.contains("Estimated air movement."), legend.label)
        XCTAssertFalse(legend.label.contains("Air from a supply"), "folded: \(legend.label)")
        element("review.airflowLegendFold", in: app).tap()
        XCTAssertTrue(legend.label.contains("Air from a supply"), "open: \(legend.label)")
        save("calm-review-airflow-legend", of: app)
    }

    func testTheScanCompletionShowsOneHeadlineAndTheRestUnderMore() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-scanCompleteHarness"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitForExistence(timeout: 10))
        // Task 39: the model file that could not be made is for information, a note under "More".
        let notices = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ["scan.alignmentWarning", "scan.completeWarning", "scan.choiceError", "scan.note"]))
        XCTAssertEqual(notices.count, 1, "One headline")
        XCTAssertTrue(element("scan.alignmentWarning", in: app).exists, "The check of the scan says what to do first")
        app.openDetails("scan.moreNotices")
        XCTAssertEqual(notices.count, 3, "The others one tap away")
        save("calm-scan-complete-notices", of: app)
    }

    func testTheExportCheckListIsOneLineUntilAsked() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        element("project.exportButton", in: app).tap()
        element("export.startButton", in: app).tap()
        let summary = element("export.checklist.summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 60))
        XCTAssertEqual(summary.label, "Checked")
        XCTAssertFalse(text("manifest.json exists", in: app).exists, "The list waits behind a tap when all passed")
        app.openDetails("export.checklist.toggle")
        XCTAssertTrue(text("manifest.json exists", in: app).waitForExistence(timeout: 5))
        save("calm-export-checklist", of: app)
    }
}
