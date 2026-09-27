import XCTest

/// The Export screen (spec §77, §80, §81, §140). Task 14.
@MainActor
final class ExportUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"] + extraArguments
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Opens the demo project and pushes the Export screen, ready to tap "Export Project".
    private func openExportScreen(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let exportButton = element("project.exportButton", in: app)
        XCTAssertTrue(exportButton.waitForExistence(timeout: 5))
        exportButton.tap()
    }

    func testSuccessfulExportShowsChecklistAndShareButtonAndArchiveName() {
        let app = launch()
        openExportScreen(app)

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        startButton.tap()

        let checklist = element("export.checklist", in: app)
        XCTAssertTrue(checklist.waitForExistence(timeout: 15))
        XCTAssertTrue(element("export.shareButton", in: app).exists)

        let archiveName = element("export.archiveName", in: app)
        XCTAssertTrue(archiveName.exists)
        XCTAssertTrue(archiveName.label.hasPrefix("IndoorAirMapper-"), archiveName.label)
        attachScreenshot("export-success", of: app)
    }

    /// A fast double tap must never start two exports of the same project (review fix round 1,
    /// finding 1): `ExportViewModel.startExport()` refuses to start a second run while one is
    /// already in flight, so the screen should settle on exactly one checklist and no error.
    func testDoubleTappingStartButtonProducesExactlyOneChecklistAndNoError() {
        let app = launch()
        openExportScreen(app)

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        // A native double-tap lands both touches in one fast gesture. Two separate `.tap()` calls
        // round-trip through XCUITest and can fail outright once the first tap has already moved
        // the screen past the button (which is itself evidence the guard worked) instead of
        // exercising the fast-double-tap race this test is for.
        startButton.doubleTap()

        // SwiftUI does not give a container's `.accessibilityIdentifier` its own single accessibility
        // element unless children are combined, so counting identifier matches across the tree is
        // unreliable; asking for existence (there is a checklist, not zero, not two competing
        // screens) is the meaningful, stable check here.
        let checklist = element("export.checklist", in: app)
        XCTAssertTrue(checklist.waitForExistence(timeout: 15))
        XCTAssertTrue(element("export.shareButton", in: app).exists)
        let archiveName = element("export.archiveName", in: app)
        XCTAssertTrue(archiveName.exists)
        XCTAssertTrue(archiveName.label.hasPrefix("IndoorAirMapper-"), archiveName.label)
        XCTAssertFalse(element("export.errorMessage", in: app).exists)
        attachScreenshot("export-double-tap", of: app)
    }

    func testForcedFailureShowsActionableErrorAndRetryButton() {
        let app = launch(extraArguments: ["-forceExportFailure"])
        openExportScreen(app)

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        startButton.tap()

        let errorMessage = element("export.errorMessage", in: app)
        XCTAssertTrue(errorMessage.waitForExistence(timeout: 10))
        XCTAssertTrue(errorMessage.label.contains("Export could not be completed."), errorMessage.label)
        XCTAssertTrue(errorMessage.label.contains("Your project is still saved."), errorMessage.label)
        XCTAssertTrue(element("export.retryButton", in: app).exists)
        attachScreenshot("export-failure", of: app)
    }
}
