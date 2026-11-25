import XCTest

/// Task b111 (the owner: "can you detect tilted vents from the detection? ... If it only shows up when you add one
/// manually don't do it"): a vent the scan found leaning from its wall is drawn tilted in Review in 3D, with no
/// "Shown flat" note. The demo's return vent is seeded as such a vent (`-seedTiltedVent`, 30 degrees down). What the
/// scene draws is read from a debug element (`-reviewPlacementProbes`), never from pixels. Light and dark.
@MainActor
final class TiltedVentUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testATiltedVentIsDrawnTiltedWithNoShownFlatNote() {
        checkTiltedVent(dark: false)
    }

    func testATiltedVentIsDrawnTiltedInDarkMode() {
        checkTiltedVent(dark: true)
    }

    private func checkTiltedVent(dark: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-seedTiltedVent", "-reviewPlacementProbes"] + (dark ? ["-uiTestingDarkMode"] : [])
        app.launch()
        let review = element("room.reviewButton", in: app)
        let card = element("projects.card.Demo Classroom", in: app)
        if QuickWait.firstOf([review, card], timeout: 10) != 0 {
            XCTAssertTrue(card.waitUntilExists(timeout: 10))
            card.tap()
            let room = element("project.viewRoom.Classroom 101", in: app)
            XCTAssertTrue(room.waitUntilExists(timeout: 10))
            room.tap()
        }
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.resetButton", in: app).waitUntilExists(timeout: 10))

        let plates = element("review.debug.ventPlates", in: app)
        XCTAssertTrue(plates.waitUntilExists(timeout: 10))
        XCTAssertEqual(plates.value as? String, "Return 1 tilt=30; Supply 1 flat; Supply 2 flat", "only the scan's leaning vent is tilted")

        app.segmentedControls.buttons["Vents"].tap()
        let row = app.buttons.matching(identifier: "review.hvacRow").matching(NSPredicate(format: "label BEGINSWITH %@", "Return 1")).firstMatch
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "the return vent is listed")
        row.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("review.inspector.shownFlat", in: app).waitUntilExists(timeout: 2), "no Shown flat note when the tilt is drawn")
        keep("b111-tilted-vent-\(dark ? "dark" : "light")")
    }
}
