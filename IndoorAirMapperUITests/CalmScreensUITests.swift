import XCTest

/// Task 35: each changed screen's first view holds no more than the rule allows, and its details
/// open with one tap.
@MainActor
final class CalmScreensUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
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

    func testTheRoomTabShowsNameAndSizeFirstAndTheRestInClosedGroups() {
        let app = openReview()
        XCTAssertTrue(element("review.room.sizeLine", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("review.room.sizeLine", in: app).label.contains("8.00 m"), element("review.room.sizeLine", in: app).label)
        for hidden in ["review.samplerCount", "review.openingRow.Door 1", "review.objectLegend.Table"] {
            XCTAssertFalse(element(hidden, in: app).exists, "\(hidden) waits behind a tap")
        }
        XCTAssertFalse(text("Floor area", in: app).exists)
        let panel = element("review.roomPanel", in: app)
        app.openDetails("review.room.countsGroup", scrolling: panel)
        XCTAssertTrue(element("review.samplerCount", in: app).waitForExistence(timeout: 5))
        app.openDetails("review.room.sizeGroup", scrolling: panel)
        XCTAssertTrue(text("Floor area", in: app).waitForExistence(timeout: 5))
    }

    func testTheSamplerInspectorShowsFourThingsAndTheRestUnderDetails() {
        let app = openReview()
        element("review.segment.Samplers", in: app).tap()
        element("review.samplerRow.AE-104", in: app).tap()
        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        XCTAssertTrue(text("Height above floor", in: app).exists)
        XCTAssertTrue(text("Stands", in: app).exists)
        XCTAssertFalse(text("Nearest supply", in: app).exists, "The distances are details")
        app.openDetails("review.inspector.details", scrolling: inspector)
        let nearest = text("Nearest supply", in: app)
        for _ in 0..<4 where !(nearest.exists && nearest.isHittable) { inspector.swipeUp() }
        XCTAssertTrue(nearest.waitForExistence(timeout: 5))
    }

    func testASuggestionShowsItsLabelAndOneLineAndTheRestUnderDetails() {
        let app = openReview()
        element("review.segment.Samplers", in: app).tap()
        element("review.suggest", in: app).tap()
        app.buttons["Apollo"].tap()
        let row = element("review.suggestion.row.0", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertFalse(element("review.suggestion.sentence.0", in: app).exists)
        XCTAssertFalse(element("review.suggestion.why.0", in: app).exists)
        XCTAssertFalse(element("review.suggestion.notKnown.0", in: app).exists)
        XCTAssertTrue(element("review.suggestion.note", in: app).exists, "The note that this is not a measurement stays")
        app.openDetails("review.suggestion.details.0")
        XCTAssertTrue(element("review.suggestion.sentence.0", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("review.suggestion.why.0", in: app).exists)
    }

    func testTheAirflowLegendStartsFolded() {
        let app = openReview()
        element("review.segment.Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let disclaimer = app.alerts["ESTIMATED AIR MOVEMENT"]
        if disclaimer.waitForExistence(timeout: 5) { disclaimer.buttons["Continue"].firstMatch.tap() }
        let legend = element("review.airflowLegend", in: app)
        XCTAssertTrue(legend.waitForExistence(timeout: 15))
        XCTAssertTrue(legend.label.contains("Qualitative estimate"), legend.label)
        XCTAssertFalse(legend.label.contains("Air from a supply"), "folded: \(legend.label)")
        element("review.airflowLegendFold", in: app).tap()
        XCTAssertTrue(legend.label.contains("Air from a supply"), "open: \(legend.label)")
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
        XCTAssertEqual(summary.label, "All checks passed")
        XCTAssertFalse(text("manifest.json exists", in: app).exists, "The list waits behind a tap when all passed")
        app.openDetails("export.checklist.toggle")
        XCTAssertTrue(text("manifest.json exists", in: app).waitForExistence(timeout: 5))
    }
}
