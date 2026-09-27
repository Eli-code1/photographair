import XCTest

/// Live AR annotation. The simulator has no AR session holding the frame of a scan, so the
/// screen must refuse to place and explain what to do instead (docs/AR-SESSION-RULES.md). The
/// placing flows themselves need a LiDAR iPad and are covered by `-deviceSelfTest annotate`.
@MainActor
final class AnnotateUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoRoom() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        return app
    }

    func testAnnotateWithoutAScanOfThisRoomExplainsAndCloses() {
        let app = openDemoRoom()
        let annotate = element("room.annotateButton", in: app)
        XCTAssertTrue(annotate.waitForExistence(timeout: 5))
        annotate.tap()

        let message = element("annotate.notAvailable", in: app)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Live AR annotation is available right after scanning this room. To change annotations later, use Review in 3D."].exists)
        // Nothing that could place an annotation is offered.
        XCTAssertFalse(element("annotate.tool.sampler", in: app).exists)
        XCTAssertFalse(element("annotate.place", in: app).exists)

        element("annotate.close", in: app).tap()
        XCTAssertTrue(annotate.waitForExistence(timeout: 5))
        XCTAssertFalse(message.exists)
    }
}
