import XCTest

/// Audit TEST-3: no test proved that what a person records survives leaving or closing the app. Every relaunch used the
/// in-memory store or a fresh empty folder. These tests open the same disk store again after the app was closed
/// (`-uiTestingDiskStoreAt <name>`), and send the app to the Home Screen during an edit.
@MainActor
final class RelaunchUITests: XCTestCase {
    private var storeName = ""

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        storeName = "relaunch-" + UUID().uuidString
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func launch(seeding: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingDiskStoreAt", storeName, "-releaseNotes.lastSeenBuild", "999999"]
            + (seeding ? ["-seedDemoProject"] : [])
        app.launch()
        return app
    }

    private func openDemoRoom(_ app: XCUIApplication) {
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15), "the demo project is there")
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
    }

    /// Selects what the room number field holds and types `text` over it.
    private func typeRoomNumber(_ text: String, in app: XCUIApplication) -> XCUIElement {
        let field = app.textFields["room.roomNumberField"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "the room number field")
        field.tap()
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "hasKeyboardFocus == true"), on: field, timeout: 10))
        for _ in 0..<3 where !((field.value as? String) ?? "").isEmpty && (field.value as? String) != field.placeholderValue {
            app.typeKey("a", modifierFlags: .command)
            app.typeText(XCUIKeyboardKey.delete.rawValue)
        }
        app.typeText(text)
        return field
    }

    func testARoomNumberIsThereAfterTheAppIsClosedFromTheHomeScreen() {
        let app = launch(seeding: true)
        openDemoRoom(app)
        _ = typeRoomNumber("214A", in: app)
        // Leaving the foreground saves at once (the form waits 0.6 s while typing).
        XCUIDevice.shared.press(.home)
        app.terminate()

        let again = launch(seeding: false)
        openDemoRoom(again)
        let field = again.textFields["room.roomNumberField"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        XCTAssertEqual(field.value as? String, "214A")
    }

    func testARoomNumberIsThereAfterLeavingTheRoomAndClosingTheApp() {
        let app = launch(seeding: true)
        openDemoRoom(app)
        _ = typeRoomNumber("B12", in: app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("project.viewRoom.Classroom 101", in: app).waitUntilExists(timeout: 5))
        app.terminate()

        let again = launch(seeding: false)
        openDemoRoom(again)
        let field = again.textFields["room.roomNumberField"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        XCTAssertEqual(field.value as? String, "B12")
    }

    func testASamplerAddedInReviewIn3DIsThereAfterARelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingDiskStoreAt", storeName, "-releaseNotes.lastSeenBuild", "999999", "-seedDemoProject", "-reviewPlacementProbes"]
        app.launch()
        openDemoRoom(app)
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        element("review.add", in: app).tap()
        let sampler = element("review.add.sampler", in: app)
        XCTAssertTrue(sampler.waitUntilExists(timeout: 5))
        sampler.tap()
        let choice = app.buttons["AerosolSense"]
        XCTAssertTrue(choice.waitUntilExists(timeout: 5))
        choice.tap()
        let probe = element("review.probe.tableTop", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5))
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        element("review.place.confirm", in: app).tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitUntilExists(timeout: 5))
        samplerID.tap()
        samplerID.typeText("AS-301")
        element("review.place.sampler.save", in: app).tap()
        XCTAssertTrue(element("review.marker.AS-301", in: app).waitUntilExists(timeout: 10), "placed")
        app.terminate()

        let again = launch(seeding: false)
        openDemoRoom(again)
        element("room.reviewButton", in: again).tap()
        XCTAssertTrue(element("review.marker.AS-301", in: again).waitUntilExists(timeout: 15), "the sampler is still there")
        XCTAssertTrue(element("review.marker.AE-104", in: again).exists)
    }
}
