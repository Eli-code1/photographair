import XCTest

/// The Export screen (spec §77, §80, §81, §140). Task 14.
@MainActor
final class ExportUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-uiTestingExportReadout"] + extraArguments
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

    /// Opens the demo project and pushes the Export screen, ready to tap Project Files.
    private func openExportScreen(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let exportButton = element("project.exportButton", in: app)
        XCTAssertTrue(exportButton.waitUntilExists(timeout: 5))
        exportButton.tap()
    }

    func testSuccessfulExportShowsChecklistAndShareButtonAndArchiveName() {
        let app = launch()
        openExportScreen(app)

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitUntilExists(timeout: 5))
        startButton.tap()

        let checklist = element("export.checklist", in: app)
        XCTAssertTrue(checklist.waitUntilExists(timeout: 15))
        XCTAssertTrue(element("export.shareButton", in: app).exists)

        let archiveName = element("export.archiveName", in: app)
        XCTAssertTrue(archiveName.exists)
        XCTAssertTrue(archiveName.label.hasPrefix("IndoorAirMapper-"), archiveName.label)
        // Audit TEST-11: the ZIP itself, opened: it has files and every room of the project.
        let archive = element("export.debug.archive", in: app)
        XCTAssertTrue(archive.waitUntilExists(timeout: 5))
        let value = (archive.value as? String) ?? ""
        let numbers = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        XCTAssertEqual(numbers.count, 3, value)
        XCTAssertGreaterThan(numbers.first ?? 0, 0, "the archive has files: \(value)")
        XCTAssertGreaterThan(numbers.dropFirst().first ?? 0, 0, "the archive has a room: \(value)")
        XCTAssertEqual(numbers.dropFirst().first, numbers.last, "every room is in the archive: \(value)")
        attachScreenshot("export-success", of: app)
    }

    /// A fast double tap must never start two exports of the same project (review fix round 1,
    /// finding 1): `ExportViewModel.startExport()` refuses to start a second run while one is
    /// already in flight, so one export runs (audit TEST-11: read from the screen's count) and the
    /// screen settles on its checklist with no error.
    func testDoubleTappingStartButtonStartsOneExportAndNoError() {
        let app = launch()
        openExportScreen(app)

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitUntilExists(timeout: 5))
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
        XCTAssertTrue(checklist.waitUntilExists(timeout: 15))
        XCTAssertTrue(element("export.shareButton", in: app).exists)
        let archiveName = element("export.archiveName", in: app)
        XCTAssertTrue(archiveName.exists)
        XCTAssertTrue(archiveName.label.hasPrefix("IndoorAirMapper-"), archiveName.label)
        XCTAssertFalse(element("export.errorMessage", in: app).exists)
        XCTAssertEqual(element("export.debug.runs", in: app).value as? String, "runs=1", "one export ran")
        attachScreenshot("export-double-tap", of: app)
    }

    func testForcedFailureShowsActionableErrorAndRetryButton() {
        let app = launch(extraArguments: ["-forceExportFailure"])
        openExportScreen(app)

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitUntilExists(timeout: 5))
        startButton.tap()

        let errorMessage = element("export.errorMessage", in: app)
        XCTAssertTrue(errorMessage.waitUntilExists(timeout: 10))
        XCTAssertTrue(errorMessage.label.contains("The export couldn't be completed."), errorMessage.label)
        XCTAssertTrue(errorMessage.label.contains("Your project is still saved."), errorMessage.label)
        XCTAssertTrue(element("export.retryButton", in: app).exists)
        attachScreenshot("export-failure", of: app)
    }
}
