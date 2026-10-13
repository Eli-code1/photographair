import XCTest

/// Once Save (or Place Here for a move) was tapped, Cancel and the tabs are off until the write
/// has ended, and the saved position is on screen afterwards. `-reviewSlowPlacementSaves` makes
/// the write wait 6 seconds, so the test can try Cancel and a tab switch while it runs.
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
        // Task 35: most rows are under Details.
        if !target.exists, app.descendants(matching: .any).matching(identifier: "review.inspector.details").firstMatch.exists {
            app.openDetails("review.inspector.details")
        }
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
        // The review opens on the Room tab, so another tab is tried.
        let hvacTab = element("review.segment.Vents", in: app)
        cancel.tap()
        hvacTab.tap()
        XCTAssertFalse(hvacTab.isSelected, "The tabs are off while the move is saved")
        XCTAssertTrue(element("review.place.banner", in: app).exists, "Nothing stopped the save")

        XCTAssertTrue(element("review.place.banner", in: app).waitForNonExistence(timeout: 12), "The save ended")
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

        // XCUITest reports a bar button in a sheet as enabled even when SwiftUI disabled it, so
        // this checks what matters: Cancel during the save closes nothing and stops nothing.
        let cancel = element("review.place.form.cancel", in: app)
        XCTAssertTrue(cancel.exists)
        cancel.tap()
        XCTAssertTrue(element("review.place.sampler.samplerID", in: app).exists, "Cancel did not close the form while saving")

        XCTAssertTrue(cancel.waitForNonExistence(timeout: 12), "The form closes when the save has ended")
        revealInInspector("Sampler AS-777", in: app)
    }
}

/// Every button of the placement controls is at least 44 by 44 points.
@MainActor
final class ReviewPlacementControlSizeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testEveryPlacementButtonIsAtLeast44Points() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes"]
        app.launch()
        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        element("projects.card.Demo Classroom").tap()
        let room = element("project.viewRoom.Classroom 101")
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        element("room.reviewButton").tap()
        XCTAssertTrue(element("review.marker.AE-104").waitForExistence(timeout: 10))
        element("review.add").tap()
        element("review.add.sampler").tap()
        // An Apollo, which has the raise arrows (an AerosolSense has none).
        app.buttons["Apollo"].tap()
        let probe = element("review.probe.tableTop")
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("review.place.nudge.up").waitForExistence(timeout: 5))

        var checked = 0
        for container in ["review.place.banner", "review.place.height", "review.place.nudge"] {
            let buttons = element(container).descendants(matching: .button).allElementsBoundByIndex
            for button in buttons where button.exists {
                XCTAssertGreaterThanOrEqual(button.frame.width, 44, "\(button.identifier) \(button.label) is \(button.frame.size)")
                XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(button.identifier) \(button.label) is \(button.frame.size)")
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 10, "The banner, height, and nudge buttons were found")
    }
}
