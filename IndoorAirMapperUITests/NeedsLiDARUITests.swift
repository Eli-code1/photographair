import XCTest

/// Build 84: a device without LiDAR opens to one calm screen. `-uiTestingNoLiDAR` forces it in the simulator.
@MainActor
final class NeedsLiDARUITests: XCTestCase {
    func testTheNeedsLiDARScreenShowsItsTextsAndOneButtonToTheDemo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-uiTestingNoLiDAR"]
        app.launch()

        let screen = app.descendants(matching: .any).matching(identifier: "needsLiDAR.screen").firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "needs LiDAR: the screen")
        XCTAssertTrue(app.staticTexts["PhotographAir Needs LiDAR"].exists, "needs LiDAR: the title")
        XCTAssertTrue(app.staticTexts["needsLiDAR.line"].exists, "needs LiDAR: the line")
        XCTAssertEqual(app.buttons.count, 1, "needs LiDAR: one button")
        XCTAssertTrue(app.buttons["Look at the Demo Room"].exists, "needs LiDAR: the demo button")
        XCTAssertFalse(app.navigationBars["Projects"].exists, "needs LiDAR: not the projects screen")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "needs-lidar"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Task b100: the button adds the demo project and opens it.
    func testTheDemoButtonOpensTheDemoProject() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-uiTestingNoLiDAR"]
        app.launch()

        let button = app.buttons["Look at the Demo Room"]
        XCTAssertTrue(button.waitUntilExists(timeout: 10), "demo: the button")
        button.tap()
        let title = app.navigationBars["Demo Classroom"].exists ? app.navigationBars["Demo Classroom"] : app.staticTexts["Demo Classroom"]
        XCTAssertTrue(app.navigationBars["Demo Classroom"].waitUntilExists(timeout: 15) || title.exists, "demo: the demo project opens")
        XCTAssertFalse(app.staticTexts["needsLiDAR.line"].exists, "demo: no longer the needs LiDAR screen")
    }
}
