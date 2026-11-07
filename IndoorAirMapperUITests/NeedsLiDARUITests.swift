import XCTest

/// Build 84: a device without LiDAR opens to one calm screen. `-uiTestingNoLiDAR` forces it in the simulator.
@MainActor
final class NeedsLiDARUITests: XCTestCase {
    func testTheNeedsLiDARScreenShowsItsTextsAndNothingToTap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-uiTestingNoLiDAR"]
        app.launch()

        let screen = app.descendants(matching: .any).matching(identifier: "needsLiDAR.screen").firstMatch
        XCTAssertTrue(screen.waitUntilExists(timeout: 10), "needs LiDAR: the screen")
        XCTAssertTrue(app.staticTexts["PhotographAir needs LiDAR"].exists, "needs LiDAR: the title")
        XCTAssertTrue(app.staticTexts["needsLiDAR.line"].exists, "needs LiDAR: the line")
        XCTAssertEqual(app.buttons.count, 0, "needs LiDAR: nothing to tap")
        XCTAssertFalse(app.navigationBars["Projects"].exists, "needs LiDAR: not the projects screen")

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "needs-lidar"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
