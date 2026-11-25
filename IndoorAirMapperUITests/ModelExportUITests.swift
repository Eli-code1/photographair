import XCTest

/// "Export 3D Models Only" on the Export screen: the room models as plain files, no data files.
@MainActor
final class ModelExportUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"] + extraArguments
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

    private func openModelExport(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 20))
        card.tap()
        let exportButton = element("project.exportButton", in: app)
        XCTAssertTrue(exportButton.waitUntilExists(timeout: 10))
        exportButton.tap()
        let modelsButton = element("export.modelsButton", in: app)
        XCTAssertTrue(modelsButton.waitUntilExists(timeout: 10))
        attachScreenshot("export-screen-with-models-button", of: app)
        modelsButton.tap()
    }

    func testFilesAreListedWithAShareButtonAndTheRoomsWithoutAModel() {
        let app = launch(extraArguments: ["-sampleRoomModels"])
        openModelExport(app)

        XCTAssertTrue(element("modelExport.shareAllButton", in: app).waitUntilExists(timeout: 15))
        XCTAssertTrue(element("modelExport.file.Sample-classroom-101.usdz", in: app).exists)
        XCTAssertTrue(element("modelExport.file.Sample-lab-b.usdz", in: app).exists)
        XCTAssertTrue(element("modelExport.share.Sample-lab-b.usdz", in: app).exists)
        XCTAssertTrue(app.staticTexts["Hallway"].exists)
        XCTAssertTrue(element("modelExport.explanation", in: app).exists)
        XCTAssertFalse(element("modelExport.errorMessage", in: app).exists)
        attachScreenshot("model-export-files", of: app)
    }

    /// The demo project was never scanned with RoomPlan, so no room of it has a model: 3D Models Only
    /// says so and offers nothing to share. The demo classroom has stored geometry, samplers, and
    /// vents, so 3D Models With Samplers and Vents is the real export, with no stand-in. And the full
    /// export still works from the same screen. (Three tests until build 83, one after the other on
    /// one launch, back to the Export screen between them.)
    func testModelsOnlySaysThereAreNoneWithPlacementsTheyAreMadeAndTheFullExportWorks() {
        let app = launch()
        openModelExport(app)

        let message = element("modelExport.errorMessage", in: app)
        XCTAssertTrue(message.waitUntilExists(timeout: 15), "models only: the message")
        XCTAssertTrue(message.label.contains("no 3D model yet"), message.label)
        XCTAssertFalse(element("modelExport.shareAllButton", in: app).exists, "models only: nothing to share")
        XCTAssertTrue(element("modelExport.retryButton", in: app).exists, "models only: Try Again")
        attachScreenshot("model-export-no-models", of: app)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let annotatedButton = element("export.annotatedModelsButton", in: app)
        XCTAssertTrue(annotatedButton.waitUntilExists(timeout: 10), "with placements: the choice")
        annotatedButton.tap()
        XCTAssertTrue(element("modelExport.shareAllButton", in: app).waitUntilExists(timeout: 20), "with placements: Share All")
        XCTAssertFalse(element("modelExport.errorMessage", in: app).exists, "with placements: no message")
        let files = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'modelExport.file.' AND identifier ENDSWITH '-annotated.usdz'"))
        XCTAssertGreaterThanOrEqual(files.count, 1, "with placements: a file")
        XCTAssertTrue(element("modelExport.explanation", in: app).label.contains("samplers, vents"), "with placements: the explanation")
        attachScreenshot("model-export-annotated", of: app)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitUntilExists(timeout: 10), "full export: Project Files")
        startButton.tap()
        XCTAssertTrue(element("export.checklist", in: app).waitUntilExists(timeout: 30), "full export: the check list")
    }
}
