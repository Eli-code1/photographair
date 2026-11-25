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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        return app
    }

    /// Design D (review D, J7): the Room tab is one plain list with the values showing. The sampler
    /// inspector shows four things and the rest under Details. Design batch C: a suggestion is one line
    /// per spot and "Why here?", no Details fold and no disclaimer. (Three tests until build 83, one
    /// after the other on one launch. The folded airflow legend, a fourth, is checked step by step in
    /// ReviewUITests.testTheReviewOpensListsObjectsAndShowsAirflowWithoutNumbers.)
    func testTheRoomTabTheSamplerInspectorAndASuggestionShowLittleAtFirst() {
        let app = openReview()
        XCTAssertTrue(element("review.room.sizeLine", in: app).waitUntilExists(timeout: 5), "room tab: the size line")
        XCTAssertTrue(element("review.room.sizeLine", in: app).label.contains("8.00 m"), element("review.room.sizeLine", in: app).label)
        XCTAssertTrue(text("Floor area", in: app).exists, "room tab: Floor area")
        XCTAssertTrue(text("Volume", in: app).exists, "room tab: Volume")
        XCTAssertFalse(element("review.samplerCount", in: app).exists, "room tab: the counts are the other tabs")
        XCTAssertFalse(element("review.room.countsGroup", in: app).exists, "room tab: no counts group")
        XCTAssertFalse(element("review.room.sizeGroup", in: app).exists, "room tab: no closed boxes")
        save("calm-review-room", of: app)

        element("review.segment.Samplers", in: app).tap()
        let samplerRow = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(samplerRow.waitUntilExists(timeout: 10), "inspector: the Samplers panel lists AE-104")
        samplerRow.tap()
        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitUntilExists(timeout: 5), "inspector: opens")
        // Task b108: one height, the intake's, and what it stands on in one word.
        XCTAssertTrue(text("Intake height", in: app).exists, "inspector: Intake height")
        XCTAssertTrue(text("Stands on", in: app).exists, "inspector: Stands on")
        XCTAssertFalse(text("Height above floor", in: app).exists, "inspector: no second height")
        XCTAssertFalse(text("Nearest supply", in: app).exists, "inspector: the distances are details")
        app.openDetails("review.inspector.details", scrolling: inspector)
        let nearest = text("Nearest supply", in: app)
        app.scrollGently(to: nearest, in: inspector)
        XCTAssertTrue(nearest.waitUntilExists(timeout: 5), "inspector: Nearest supply under Details")
        save("calm-review-inspector-details", of: app)
        element("review.inspector.done", in: app).tap()

        let suggest = element("review.suggest", in: app)
        XCTAssertTrue(suggest.waitUntilExists(timeout: 5), "suggestion: Suggest a spot")
        suggest.tap()
        app.buttons["Apollo"].tap()
        let row = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 20), "suggestion: the first spot")
        XCTAssertTrue(element("review.suggestion.why.0", in: app).exists, "Why here? on the first view")
        XCTAssertFalse(element("review.suggestion.details.0", in: app).exists, "No Details fold")
        XCTAssertFalse(element("review.suggestion.notKnownGroup", in: app).exists, "No fold of what the app did not know")
        XCTAssertFalse(element("review.suggestion.note", in: app).exists, "No disclaimer (J23)")
        XCTAssertFalse(app.staticTexts["A suggestion, not a measurement. You decide."].exists)
        XCTAssertFalse(element("review.suggestion.about", in: app).exists, "No About sheet (J27)")
        save("calm-review-suggestions", of: app)
    }

    func testTheScanCompletionShowsOneHeadlineAndTheRestUnderMore() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-scanCompleteHarness"]
        app.launch()
        XCTAssertTrue(element("scan.completeTitle", in: app).waitUntilExists(timeout: 10))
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
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        element("project.exportButton", in: app).tap()
        element("export.startButton", in: app).tap()
        let summary = element("export.checklist.summary", in: app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 60))
        XCTAssertEqual(summary.label, "Checked")
        XCTAssertFalse(text("manifest.json exists", in: app).exists, "The list waits behind a tap when all passed")
        app.openDetails("export.checklist.toggle")
        XCTAssertTrue(text("manifest.json exists", in: app).waitUntilExists(timeout: 5))
        save("calm-export-checklist", of: app)
    }
}
