import XCTest

/// Task 45: placing in the 3D review is easy, also on the ceiling. The demo room, with the DEBUG
/// probes at known model spots; every tap and drag goes through the app's real gesture view.
/// Screenshots go to REVIEW_SCREENSHOT_DIR when it is set.
@MainActor
final class ReviewPlanPlacingUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-reviewPlacementProbes"] + extra
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitUntilExists(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
        return app
    }

    private func addVent(_ type: String, in app: XCUIApplication) {
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        let choice = app.buttons[type]
        XCTAssertTrue(choice.waitUntilExists(timeout: 5))
        choice.tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitUntilExists(timeout: 5))
    }

    private func addSampler(_ type: String, in app: XCUIApplication) {
        element("review.add", in: app).tap()
        let sampler = element("review.add.sampler", in: app)
        XCTAssertTrue(sampler.waitUntilExists(timeout: 5))
        sampler.tap()
        let choice = app.buttons[type]
        XCTAssertTrue(choice.waitUntilExists(timeout: 5))
        choice.tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitUntilExists(timeout: 5))
    }

    private func probe(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let probe = element("review.probe.\(name)", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5), "No probe \(name) on screen", file: file, line: line)
        return probe
    }

    private func description(in app: XCUIApplication) -> String {
        let text = element("review.place.description", in: app)
        XCTAssertTrue(text.waitUntilExists(timeout: 5))
        return text.label
    }

    /// The elevation from the scene's camera description ("az=.. el=.. ..."): Top looks straight down.
    private func elevation(in app: XCUIApplication) -> Double {
        let value = (element("review.scene", in: app).value as? String) ?? ""
        guard let range = value.range(of: #"el=(-?\d+\.\d+)"#, options: .regularExpression) else { return .nan }
        return Double(value[range].dropFirst(3)) ?? .nan
    }

    /// Audit TEST-11: Top or 3D was tapped; waits for the camera to get there instead of a fixed second.
    private func waitForView(top: Bool, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let arrived = QuickWait.until(timeout: 5) { top ? elevation(in: app) > 89 : elevation(in: app) < 80 }
        XCTAssertTrue(arrived, "\(top ? "Top" : "3D"): elevation \(elevation(in: app))", file: file, line: line)
        // And the camera stands still (its description the same on two looks in a row).
        let scene = element("review.scene", in: app)
        var last: String?
        let still = QuickWait.until(timeout: 5) {
            let now = scene.value as? String
            defer { last = now }
            return now != nil && now == last
        }
        XCTAssertTrue(still, "the camera stopped moving", file: file, line: line)
    }

    /// Audit TEST-11: the iPad was turned; waits for the screen to have turned and the 3D view to stand still.
    private func waitForTurn(landscape: Bool, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(QuickWait.untilTurned(app, landscape: landscape, steady: element("review.scene", in: app)), "turned", file: file, line: line)
    }

    private func capture(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["REVIEW_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: 1 and 2: the ceiling from Top

    func testAVentGoesOnTheCeilingFromTopWithOneTap() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        waitForView(top: true, in: app)
        addVent("Air goes in", in: app)
        // From Top a vent starts on the ceiling.
        XCTAssertTrue(app.buttons["Ceiling"].isSelected, "Ceiling is chosen at the start in Top")
        capture("t45-top-ceiling-chosen-portrait")

        probe("ceilingPlan", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(description(in: app), "On the ceiling, 3.00 m above the floor")
        capture("t45-top-vent-on-ceiling-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForTurn(landscape: true, in: app)
        XCTAssertEqual(description(in: app), "On the ceiling, 3.00 m above the floor")
        capture("t45-top-vent-on-ceiling-landscape")

        // In 3D the ceiling stays drawn, see-through, while it is the target.
        element("review.view.3d", in: app).tap()
        waitForView(top: false, in: app)
        capture("t45-3d-ceiling-see-through-landscape")

        element("review.place.confirm", in: app).tap()
        let save = element("review.place.hvac.save", in: app)
        XCTAssertTrue(save.waitUntilExists(timeout: 5))
        save.tap()
        element("review.place.banner", in: app).assertCloses("Saved, the ghost is gone", staysGoneFor: 2)
    }

    func testATapOutsideTheWallsIsRefusedWithOnePlainLine() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        waitForView(top: true, in: app)
        addVent("Air comes out", in: app)
        // The top left corner of the view is outside the walls of the framed room.
        element("review.scene", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.2)).tap()
        let message = element("review.place.message", in: app)
        XCTAssertTrue(message.waitUntilExists(timeout: 5))
        XCTAssertEqual(message.label, "That spot is outside the walls. Tap inside the room.")
    }

    // MARK: 3: dragging

    func testASamplerGhostIsDraggedOverTheFloorAndTheViewDoesNotTurn() {
        let app = openDemoReview()
        addSampler("Apollo", in: app)
        app.buttons["Floor"].tap()
        probe("floor", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(description(in: app).hasPrefix("Intake"))
        let scene = element("review.scene", in: app)
        let cameraBefore = scene.value as? String
        let target = probe("floorOther", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let targetPoint = target.screenPoint
        capture("t45-drag-before-portrait")

        probe("ghostBase", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: target)
        // Audit TEST-11: waits for the ghost to arrive under the finger instead of a fixed second.
        let ghostBase = probe("ghostBase", in: app)
        func distanceToTarget() -> CGFloat {
            let ghost = ghostBase.frame
            return hypot(ghost.midX - targetPoint.x, ghost.midY - targetPoint.y)
        }
        XCTAssertTrue(QuickWait.until(timeout: 5) { distanceToTarget() < 30 }, "the ghost is under the finger where it was let go: \(distanceToTarget()) points away")
        XCTAssertEqual(scene.value as? String, cameraBefore, "the view does not orbit while the ghost is dragged")
        XCTAssertTrue(element("review.place.confirm", in: app).isEnabled, "letting go does not save: Place Here does")
        XCTAssertTrue(element("review.place.banner", in: app).exists)
        capture("t45-drag-after-portrait")

        // Elsewhere a one-finger move still turns the view. On an iPhone the low band of the view
        // holds Reset, 3D and Top, so the move starts higher there.
        let row: CGFloat = scene.frame.width < 600 ? 0.6 : 0.85
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: row)).press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: row)))
        XCTAssertTrue(QuickWait.until(timeout: 5) { scene.value as? String != cameraBefore }, "the view turned")
    }

    // MARK: 4: turning

    func testASamplerIsTurnedWithTheDial() {
        let app = openDemoReview()
        addSampler("Apollo", in: app)
        app.buttons["Floor"].tap()
        probe("floor", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let dial = element("review.place.dial", in: app)
        XCTAssertTrue(dial.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("review.place.turn.left", in: app).exists, "Design batch C: the dial and two fingers turn it, no turn buttons")

        let middle = dial.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: dial.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        XCTAssertEqual(dial.value as? String, "Front toward the right of the screen")
        capture("t45-dial-right-portrait")
        middle.press(forDuration: 0.1, thenDragTo: dial.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        XCTAssertEqual(dial.value as? String, "Front toward the top of the screen")

        // A picture only, nothing is checked on its side: taken when REVIEW_SCREENSHOT_DIR is set.
        if ProcessInfo.processInfo.environment["REVIEW_SCREENSHOT_DIR"] != nil {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForTurn(landscape: true, in: app)
            capture("t45-dial-top-landscape")
        }
    }

    /// XCUITest's own two-finger rotate. How a real hand turns only the iPad shows.
    func testTwoFingersTurnTheGhostAndHoldTheView() {
        let app = openDemoReview()
        addSampler("Apollo", in: app)
        app.buttons["Floor"].tap()
        probe("floor", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let dial = element("review.place.dial", in: app)
        XCTAssertTrue(dial.waitUntilExists(timeout: 5))
        let facingBefore = dial.value as? String
        let scene = element("review.scene", in: app)
        scene.rotate(.pi / 2, withVelocity: 1)
        XCTAssertTrue(QuickWait.until(timeout: 5) { dial.value as? String != facingBefore }, "the facing follows the fingers")
        capture("t45-two-finger-turn-portrait")
    }

    // MARK: 5: furniture

    func testManyChairsAreFaintAndChairsOffLeavesTheTables() {
        let app = openDemoReview(extra: ["-reviewDemoChairs"])
        let look = element("review.debug.furnitureLook", in: app)
        XCTAssertTrue(look.waitUntilExists(timeout: 5))
        XCTAssertEqual(look.value as? String, "chair faint 8, storage normal 1, table normal 1", "more than 6 chairs are drawn faint")
        capture("t45-chairs-faint-portrait")

        element("review.showMenu", in: app).tap()
        XCTAssertTrue(element("review.show.chairsFaintNote", in: app).waitUntilExists(timeout: 5))
        capture("t45-show-menu-portrait")
        let chairs = app.switches["Chairs"].firstMatch.exists ? app.switches["Chairs"].firstMatch : app.buttons["Chairs"].firstMatch
        XCTAssertTrue(chairs.waitUntilExists(timeout: 5))
        chairs.tap()
        // The menu closes on a choice; the scene now has no chairs and the table as it was.
        let chairsHidden = NSPredicate(format: "value == %@", "chair hidden 8, storage normal 1, table normal 1")
        XCTAssertTrue(QuickWait.until(chairsHidden, on: look, timeout: 5), (look.value as? String) ?? "no look")
        capture("t45-chairs-off-portrait")

        // A picture only, nothing is checked on its side: taken when REVIEW_SCREENSHOT_DIR is set.
        if ProcessInfo.processInfo.environment["REVIEW_SCREENSHOT_DIR"] != nil {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForTurn(landscape: true, in: app)
            capture("t45-chairs-off-landscape")
        }
    }

    func testFurnitureOffKeepsTheTableTheSamplerStandsOn() {
        let app = openDemoReview()
        element("review.showMenu", in: app).tap()
        let furniture = app.switches["Furniture"].firstMatch.exists ? app.switches["Furniture"].firstMatch : app.buttons["Furniture"].firstMatch
        XCTAssertTrue(furniture.waitUntilExists(timeout: 5))
        furniture.tap()
        // AE-104 of the demo stands on the table top.
        let look = element("review.debug.furnitureLook", in: app)
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "value == %@", "storage hidden 1, table faint 1"), on: look, timeout: 5), (look.value as? String) ?? "no look")
        capture("t45-furniture-off-table-faint-portrait")
    }
}
