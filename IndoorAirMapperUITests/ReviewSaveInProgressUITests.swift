import XCTest

/// Once Save (or Place Here for a move) was tapped, Cancel and the tabs are off until the write
/// has ended, and the saved position is on screen afterwards. `-reviewSlowPlacementSaves` makes
/// the write wait 3 seconds, so the test can try Cancel and a tab switch while it runs.
@MainActor
final class ReviewSaveInProgressUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes", "-reviewSlowPlacementSaves"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
        return app
    }

    private func tapProbe(_ name: String, in app: XCUIApplication) {
        let probe = element("review.probe.\(name)", in: app)
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "No probe \(name) on screen")
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func revealInInspector(_ text: String, in app: XCUIApplication) {
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        for _ in 0..<5 where !(target.exists && target.isHittable) {
            inspector.swipeUp()
        }
        XCTAssertTrue(target.waitForExistence(timeout: 3), "\(text) is not in the inspector")
    }

    func testAMoveBeingSavedCannotBeCancelledAndEndsAtTheSavedSpot() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        sleep(1)
        element("review.marker.AE-104", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let move = element("review.inspector.move", in: app)
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.tap()
        tapProbe("storageTop", in: app)
        element("review.place.confirm", in: app).tap()

        // The write is running.
        let cancel = element("review.place.cancel", in: app)
        XCTAssertTrue(cancel.exists)
        XCTAssertFalse(cancel.isEnabled, "Cancel is off while the move is saved")
        let roomTab = element("review.segment.Room", in: app)
        XCTAssertFalse(roomTab.isEnabled, "The tabs are off while the move is saved")
        cancel.tap()
        roomTab.tap()
        XCTAssertTrue(element("review.place.banner", in: app).exists, "Nothing stopped the save")

        XCTAssertTrue(element("review.place.banner", in: app).waitForNonExistence(timeout: 8), "The save ended")
        revealInInspector("2.17 m", in: app)
    }

    func testANewSamplerBeingSavedCannotBeCancelled() {
        let app = openDemoReview()
        element("review.add", in: app).tap()
        let sampler = element("review.add.sampler", in: app)
        XCTAssertTrue(sampler.waitForExistence(timeout: 5))
        sampler.tap()
        let type = app.buttons["AerosolSense"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        tapProbe("tableTop", in: app)
        element("review.place.confirm", in: app).tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitForExistence(timeout: 5))
        samplerID.tap()
        samplerID.typeText("AS-777")
        element("review.place.sampler.save", in: app).tap()

        let cancel = element("review.place.form.cancel", in: app)
        XCTAssertTrue(cancel.exists)
        XCTAssertFalse(cancel.isEnabled, "Cancel is off while the sampler is saved")
        cancel.tap()

        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8), "The form closes when the save has ended")
        revealInInspector("Sampler AS-777", in: app)
    }
}
