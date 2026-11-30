import XCTest

/// Placing and moving annotations by tapping the room model in the 3D review of the demo room.
/// Tap points are the projected screen points of known model spots (the DEBUG probe layer), and
/// every tap goes through the app's real gesture view.
@MainActor
final class ReviewPlacementUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject", "-reviewPlacementProbes"] + extraArguments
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

    private func add(_ item: String, in app: XCUIApplication) {
        element("review.add", in: app).tap()
        let button = element("review.add.\(item)", in: app)
        XCTAssertTrue(button.waitUntilExists(timeout: 5))
        button.tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitUntilExists(timeout: 5))
    }

    /// Air Sampler, then its type, as the owner does it.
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

    /// The intake height the banner shows, in meters.
    private func intakeHeight(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> Double {
        let text = description(in: app)
        guard let range = text.range(of: #"Intake (\d+\.\d+) m"#, options: .regularExpression),
              let value = Double(text[range].dropFirst("Intake ".count).dropLast(2)) else {
            XCTFail("No intake height in \(text)", file: file, line: line)
            return .nan
        }
        return value
    }

    /// A tap at a probe's projected point, through the real gesture view.
    private func tapProbe(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let probe = element("review.probe.\(name)", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5), "No probe \(name) on screen", file: file, line: line)
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func description(in app: XCUIApplication) -> String {
        let text = element("review.place.description", in: app)
        XCTAssertTrue(text.waitUntilExists(timeout: 5))
        return text.label
    }

    /// How many samplers the Samplers tab lists (design D: the Room tab has no counts).
    private func samplerCount(in app: XCUIApplication) -> String {
        element("review.segment.Samplers", in: app).tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'review.samplerRow.'"))
        _ = rows.firstMatch.waitUntilExists(timeout: 5)
        let count = rows.count
        element("review.segment.Room", in: app).tap()
        return "\(count)"
    }

    private func revealInInspector(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let inspector = element("review.inspector", in: app)
        XCTAssertTrue(inspector.waitUntilExists(timeout: 5), file: file, line: line)
        // Task 35: most rows are under Details.
        if !target.exists, app.descendants(matching: .any).matching(identifier: "review.inspector.details").firstMatch.exists {
            app.openDetails("review.inspector.details")
        }
        for _ in 0..<5 {
            guard !(target.exists && target.isHittable) else { break }
            inspector.swipeUp()
        }
        XCTAssertTrue(target.waitUntilExists(timeout: 3), "\(text) is not in the inspector", file: file, line: line)
    }

    /// The Stands on row says `surface`. The row is one LabeledContent: the system reports its label alone and the
    /// whole row ("Stands on, Storage"), so the whole row is what counts.
    private func assertStandsOn(_ surface: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let row = element("review.inspector", in: app).staticTexts["Stands on, \(surface)"]
        let texts = element("review.inspector", in: app).staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTAssertTrue(row.waitUntilExists(timeout: 3), "Stands on: \(surface) (the inspector: \(texts))", file: file, line: line)
    }

    /// Saved as PNG files when TEST_RUNNER_REVIEW_SCREENSHOT_DIR is set, and always attached.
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

    // MARK: Tests

    func testAddSamplerOnTheTableShowsTheTableHeightInTheInspector() {
        let app = openDemoReview()
        addSampler("AerosolSense", in: app)
        XCTAssertEqual(element("review.place.instruction", in: app).label, "Tap the spot where the sampler stands.")
        XCTAssertFalse(element("review.place.confirm", in: app).isEnabled, "Nothing to place before a tap")

        // It stands on the table: the intake is the top of the sampling head, 0.368 m above its base.
        tapProbe("tableTop", in: app)
        XCTAssertEqual(description(in: app), "Intake 1.12 m above the floor, on the Table")
        capture("t24-ghost-on-table")

        // An AerosolSense stands on its surface and cannot go on a tripod: no raise arrows, and the
        // banner says why (guidance version 5).
        XCTAssertFalse(element("review.place.nudge.up", in: app).exists)
        XCTAssertEqual(element("review.place.noRaise", in: app).label, "An AerosolSense stands on a surface; it can't go on a tripod.")
        // Design batch C: no nudge pad; dragging moves it along the floor.
        XCTAssertFalse(element("review.place.nudge", in: app).exists, "No nudge pad")
        XCTAssertFalse(element("review.place.nudge.left", in: app).exists)
        capture("c-aerosolsense-on-table")

        element("review.place.confirm", in: app).tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("review.place.sampler.intakeHeight", in: app).exists, "Intake height is never typed")
        XCTAssertFalse(element("review.place.sampler.cartridgeID", in: app).exists)
        samplerID.tap()
        samplerID.typeText("AS-201")
        element("review.place.sampler.save", in: app).tap()

        element("review.place.banner", in: app).assertCloses("The ghost is gone after saving", staysGoneFor: 2)
        revealInInspector("Sampler AS-201", in: app)
        revealInInspector("1.12 m", in: app)
        // Task b108 (the owner): a sampler's rows say what it stands on, not how it was placed (that stays in the
        // saved record, the export and Diagnostics).
        revealInInspector("Stands on", in: app)
        assertStandsOn("Table", in: app)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Placed on the room model")).firstMatch.exists, "no placement row for a sampler")
        capture("t24-saved-sampler-inspector")
    }

    func testAddSupplyVentOnTheCeiling() {
        let app = openDemoReview()
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        let supply = app.buttons["Air comes out"]
        XCTAssertTrue(supply.waitUntilExists(timeout: 5))
        supply.tap()
        XCTAssertEqual(element("review.place.instruction", in: app).label, "Tap the center of the supply vent.")

        element("review.debug.lookUpFromInside", in: app).tap()
        tapProbe("ceiling", in: app)
        XCTAssertEqual(description(in: app), "On the ceiling, 3.00 m above the floor")
        capture("t24-ghost-on-ceiling")

        element("review.place.confirm", in: app).tap()
        let save = element("review.place.hvac.save", in: app)
        XCTAssertTrue(save.waitUntilExists(timeout: 5))
        XCTAssertTrue(element("review.place.hvac.direction.row", in: app).exists, "Supplies are asked which way the air blows, as in AR")
        save.tap()

        revealInInspector("Supply vent", in: app)
        revealInInspector("Y 3.00 m", in: app)
        revealInInspector("Placed on the room model", in: app)
    }

    func testMoveASamplerOntoTheStorageTop() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        sleep(1)
        element("review.marker.AE-104", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let move = element("review.inspector.move", in: app)
        XCTAssertTrue(move.waitUntilExists(timeout: 5))
        move.tap()
        XCTAssertEqual(element("review.place.instruction", in: app).label, "Tap the new spot for the sampler.")

        tapProbe("storageTop", in: app)
        XCTAssertEqual(description(in: app), "Intake 2.17 m above the floor, on the Storage")
        element("review.place.confirm", in: app).tap()

        element("review.place.banner", in: app).assertCloses("move onto the storage: the ghost is gone", staysGoneFor: 2)
        revealInInspector("Sampler: AE-104", in: app)
        revealInInspector("2.17 m", in: app)
        // Task b108: what it stands on, not how it was placed.
        revealInInspector("Stands on", in: app)
        assertStandsOn("Storage", in: app)
    }

    /// Cancel, on the form or while placing, leaves the count unchanged; then a tap outside the model
    /// says so and changes nothing, and a miss after a hit keeps the ghost where it was. (Two tests
    /// until build 83, one after the other on one launch.)
    func testCancelLeavesTheCountUnchangedAndATapOutsideTheModelChangesNothing() {
        let app = openDemoReview()
        let before = samplerCount(in: app)
        XCTAssertTrue(before.contains("2"), before)

        addSampler("AerosolSense", in: app)
        tapProbe("tableTop", in: app)
        element("review.place.confirm", in: app).tap()
        let cancel = element("review.place.form.cancel", in: app)
        XCTAssertTrue(cancel.waitUntilExists(timeout: 5))
        cancel.tap()
        element("review.place.banner", in: app).assertCloses("Cancel removes the ghost", staysGoneFor: 2)
        XCTAssertEqual(samplerCount(in: app), before)

        addSampler("Apollo", in: app)
        tapProbe("tableTop", in: app)
        element("review.place.cancel", in: app).tap()
        element("review.place.banner", in: app).assertCloses("Cancel while placing removes the ghost", staysGoneFor: 2)
        XCTAssertEqual(samplerCount(in: app), before)

        // A tap outside the model says so and changes nothing (a test of its own until build 83).
        // Design D: the Reference Point tool is gone; a vent shows the same miss.
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        let notSure = app.buttons["Not sure"]
        XCTAssertTrue(notSure.waitUntilExists(timeout: 5))
        notSure.tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitUntilExists(timeout: 5))
        tapProbe("miss", in: app)
        let message = element("review.place.message", in: app)
        XCTAssertTrue(message.waitUntilExists(timeout: 5))
        XCTAssertTrue(message.label.contains("That spot is outside the room model. Tap a surface instead."), message.label)
        XCTAssertFalse(element("review.place.description", in: app).exists, "No ghost")
        XCTAssertFalse(element("review.place.confirm", in: app).isEnabled)

        // A miss after a hit keeps the ghost where it was.
        tapProbe("tableTop", in: app)
        let placed = description(in: app)
        tapProbe("miss", in: app)
        XCTAssertTrue(message.waitUntilExists(timeout: 5))
        XCTAssertEqual(description(in: app), placed)
    }

    /// The owner's tripod flow: drop an Apollo on the floor, raise it with the arrows, save.
    func testRaiseAnApolloFromTheFloorOntoATripod() {
        let app = openDemoReview()
        addSampler("Apollo", in: app)
        tapProbe("floor", in: app)
        XCTAssertEqual(description(in: app), "Intake 0.07 m above the floor")
        let down = element("review.place.nudge.down", in: app)
        XCTAssertFalse(down.isEnabled, "It cannot go below the floor it stands on")

        let up = element("review.place.nudge.up", in: app)
        XCTAssertGreaterThanOrEqual(up.frame.width, 44)
        XCTAssertGreaterThanOrEqual(up.frame.height, 44)
        // Design batch C: one column, no +10 cm buttons and no turn buttons; holding goes faster.
        XCTAssertFalse(element("review.place.nudge.up10", in: app).exists, "No +10 cm button")
        XCTAssertFalse(element("review.place.turn.left", in: app).exists, "No turn buttons")
        XCTAssertFalse(element("review.place.turn.right", in: app).exists)
        // Task b112: the presses and taps it took are kept with the result. On iOS 27.2 a held arrow repeats more slowly
        // than on iOS 26.5, so the limits leave room for that; the height must still end at 1.20 m.
        var presses = 0
        while intakeHeight(in: app) < 0.95, presses < 20 { up.press(forDuration: 1.5); presses += 1 }
        let afterPresses = intakeHeight(in: app)
        var taps = 0
        while intakeHeight(in: app) < 1.195, taps < 120 { up.tap(); taps += 1 }
        while intakeHeight(in: app) > 1.205, taps < 200 { down.tap(); taps += 1 }
        let note = XCTAttachment(string: "after \(presses) presses \(afterPresses) m; after \(taps) taps \(intakeHeight(in: app)) m")
        note.lifetime = .keepAlways
        add(note)
        XCTAssertEqual(intakeHeight(in: app), 1.2, accuracy: 0.011)
        XCTAssertTrue(down.isEnabled)
        // The height shows between the arrows.
        let value = element("review.place.heightValue", in: app)
        XCTAssertTrue(value.exists)
        XCTAssertTrue(value.label.contains("1.20 m"), value.label)
        XCTAssertGreaterThan(value.frame.minY, up.frame.minY)
        XCTAssertLessThan(value.frame.maxY, down.frame.maxY)
        // Turning with the dial keeps the height: the device only turns about the vertical.
        let dial = element("review.place.dial", in: app)
        XCTAssertTrue(dial.exists)
        let before = dial.value as? String
        dial.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: dial.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)))
        XCTAssertNotEqual(dial.value as? String, before, "The dial turned it")
        XCTAssertEqual(intakeHeight(in: app), 1.2, accuracy: 0.011)
        capture("c-apollo-on-tripod-column")

        element("review.place.confirm", in: app).tap()
        let samplerID = element("review.place.sampler.samplerID", in: app)
        XCTAssertTrue(samplerID.waitUntilExists(timeout: 5))
        samplerID.tap()
        samplerID.typeText("AP-7")
        element("review.place.sampler.save", in: app).tap()

        revealInInspector("Sampler AP-7", in: app)
        revealInInspector("1.20 m", in: app)
        XCTAssertTrue(element("review.stand.AP-7", in: app).waitUntilExists(timeout: 5), "The stand pole is drawn under the saved sampler")
        capture("t24-apollo-on-tripod-saved")
    }

    /// Design batch C (review D, J16): "Drag to turn the view, pinch to zoom." only the first time.
    func testTheGestureHintShowsOnlyTheFirstTime() {
        let app = openDemoReview(extraArguments: ["-resetGestureHint"])
        addSampler("Apollo", in: app)
        let hint = element("review.place.gestureHint", in: app)
        XCTAssertTrue(hint.waitUntilExists(timeout: 5), "Shown the first time")
        XCTAssertEqual(hint.label, "Drag to turn the view, pinch to zoom.")
        capture("c-placing-first-time-hint")
        element("review.place.cancel", in: app).tap()
        addSampler("Apollo", in: app)
        XCTAssertTrue(element("review.place.instruction", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(hint.exists, "Not shown again")
        tapProbe("floor", in: app)
        capture("c-placing-column-portrait")
        // A picture only, nothing is checked on its side: taken when REVIEW_SCREENSHOT_DIR is set.
        if ProcessInfo.processInfo.environment["REVIEW_SCREENSHOT_DIR"] != nil {
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(2)
            capture("c-placing-column-landscape")
            XCUIDevice.shared.orientation = .portrait
        }
    }

    func testHoldingRaiseSpeedsUp() {
        let app = openDemoReview()
        addSampler("Apollo", in: app)
        tapProbe("floor", in: app)
        let start = intakeHeight(in: app)
        let pressed = Date()
        element("review.place.nudge.up", in: app).press(forDuration: 2.5)
        let held = Date().timeIntervalSince(pressed)
        let gained = intakeHeight(in: app) - start
        // 1 cm steps for the first second, then 5 cm steps. Task b112: held arrows repeat at most every 0.1 s (one step
        // at the touch, then one per tick after 0.35 s), so 1 cm steps alone could gain at most 1 cm per 0.1 s held.
        // Gaining more than that proves the steps grew, however slowly the simulator repeats (on iOS 27.2 it gained
        // 0.42 m in 2.5 s, under the 0.6 m this test asked for until build 89). The time held is measured, never assumed.
        let onlySmallSteps = 0.01 + 0.01 * held / 0.1
        let note = XCTAttachment(string: String(format: "held %.2f s, gained %.2f m, 1 cm steps alone at most %.2f m", held, gained, onlySmallSteps))
        note.lifetime = .keepAlways
        add(note)
        XCTAssertGreaterThan(gained, onlySmallSteps + 0.05, "holding speeds up")
    }

    func testTappingAMarkerWhileNotPlacingStillSelectsIt() {
        let app = openDemoReview()
        element("review.marker.AE-104", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(element("review.inspector.move", in: app).exists)
    }
}
