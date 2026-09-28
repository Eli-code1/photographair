import XCTest

/// "Export 3D Models Only" on the Export screen: the room models as plain files, no data files.
@MainActor
final class ModelExportUITests: XCTestCase {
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

    private func openModelExport(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let exportButton = element("project.exportButton", in: app)
        XCTAssertTrue(exportButton.waitForExistence(timeout: 10))
        exportButton.tap()
        let modelsButton = element("export.modelsButton", in: app)
        XCTAssertTrue(modelsButton.waitForExistence(timeout: 10))
        attachScreenshot("export-screen-with-models-button", of: app)
        modelsButton.tap()
    }

    func testFilesAreListedWithAShareButtonAndTheRoomsWithoutAModel() {
        let app = launch(extraArguments: ["-sampleRoomModels"])
        openModelExport(app)

        XCTAssertTrue(element("modelExport.shareAllButton", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(element("modelExport.file.Sample-classroom-101.usdz", in: app).exists)
        XCTAssertTrue(element("modelExport.file.Sample-lab-b.usdz", in: app).exists)
        XCTAssertTrue(element("modelExport.share.Sample-lab-b.usdz", in: app).exists)
        XCTAssertTrue(app.staticTexts["Hallway"].exists)
        XCTAssertTrue(element("modelExport.explanation", in: app).exists)
        XCTAssertFalse(element("modelExport.errorMessage", in: app).exists)
        attachScreenshot("model-export-files", of: app)
    }

    /// The demo project was never scanned with RoomPlan, so no room of it has a model.
    func testProjectWithoutModelsSaysSoAndOffersNothingToShare() {
        let app = launch()
        openModelExport(app)

        let message = element("modelExport.errorMessage", in: app)
        XCTAssertTrue(message.waitForExistence(timeout: 15))
        XCTAssertTrue(message.label.contains("no 3D model yet"), message.label)
        XCTAssertFalse(element("modelExport.shareAllButton", in: app).exists)
        XCTAssertTrue(element("modelExport.retryButton", in: app).exists)
        attachScreenshot("model-export-no-models", of: app)
    }

    /// The demo classroom has stored geometry, samplers, and vents, so this is the real export,
    /// with no stand-in.
    func testModelsWithSamplersAndVentsAreMadeFromTheDemoRoom() {
        let app = launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let exportButton = element("project.exportButton", in: app)
        XCTAssertTrue(exportButton.waitForExistence(timeout: 10))
        exportButton.tap()
        let annotatedButton = element("export.annotatedModelsButton", in: app)
        XCTAssertTrue(annotatedButton.waitForExistence(timeout: 10))
        annotatedButton.tap()

        XCTAssertTrue(element("modelExport.shareAllButton", in: app).waitForExistence(timeout: 20))
        XCTAssertFalse(element("modelExport.errorMessage", in: app).exists)
        let files = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'modelExport.file.' AND identifier ENDSWITH '-annotated.usdz'"))
        XCTAssertGreaterThanOrEqual(files.count, 1)
        XCTAssertTrue(element("modelExport.explanation", in: app).label.contains("samplers, vents"))
        attachScreenshot("model-export-annotated", of: app)
    }

    func testTheFullExportStillWorksFromTheSameScreen() {
        let app = launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        card.tap()
        let exportButton = element("project.exportButton", in: app)
        XCTAssertTrue(exportButton.waitForExistence(timeout: 10))
        exportButton.tap()

        let startButton = element("export.startButton", in: app)
        XCTAssertTrue(startButton.waitForExistence(timeout: 10))
        startButton.tap()
        XCTAssertTrue(element("export.checklist", in: app).waitForExistence(timeout: 30))
    }
}
