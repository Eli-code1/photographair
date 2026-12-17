import XCTest

/// The 3D review of the demo room (spec §53 to §59, §67). Camera state is read from the scene's
/// accessibility value, and markers are reached through their projected accessibility elements;
/// taps at those points go through the app's real gesture view and RealityKit hit test.
@MainActor
final class ReviewUITests: XCTestCase {
    /// Digits followed by a speed, flow, or air-change unit (spec §67).
    private static let airflowQuantityPattern = #"\d+([.,]\d+)?\s*(m/s|CFM|ACH)"#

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

    private func openDemoReview(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"] + extraArguments
        app.launch()
        openReview(in: app)
        return app
    }

    /// From the projects list, or from the room screen when coming back from a closed review.
    private func openReview(in app: XCUIApplication) {
        let review = element("room.reviewButton", in: app)
        let card = element("projects.card.Demo Classroom", in: app)
        // The room screen when coming back from a closed review, else the projects list; whichever
        // shows first (until build 83 a launch spent 2 s looking for the room screen first).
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
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))
    }

    private func segment(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.segmentedControls.buttons[name]
    }

    private func camera(in app: XCUIApplication) -> [String: Double] {
        let text = (element("review.scene", in: app).value as? String) ?? ""
        var values: [String: Double] = [:]
        for pair in text.split(separator: " ") {
            let parts = pair.split(separator: "=")
            if parts.count == 2, let value = Double(parts[1]) { values[String(parts[0])] = value }
        }
        XCTAssertEqual(values.count, 6, "camera description: \(text)")
        return values
    }

    private func settle() { sleep(1) }

    /// The inspector is a list below the model in portrait, so rows further down need a scroll.
    /// Each row is exposed as "Label, value", so the value is matched inside the label.
    private func revealInInspector(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let inspector = element("review.inspector", in: app)
        // Task 35: most rows are under Details.
        if !target.exists, app.descendants(matching: .any).matching(identifier: "review.inspector.details").firstMatch.exists {
            app.openDetails("review.inspector.details")
        }
        // Task 85: slow drags, up and then down; a flick shot an iPhone's short inspector past the row.
        app.scrollGently(to: target, in: inspector)
        XCTAssertTrue(target.waitUntilExists(timeout: 3), "\(text) is not in the inspector", file: file, line: line)
    }

    /// Task 85: on an iPhone a tap on a field of a sheet still sliding in can miss it, and typing
    /// then fails for want of the keyboard. The tap is repeated until the field has it.
    private func focus(_ field: XCUIElement) {
        for _ in 0..<3 {
            field.tap()
            let deadline = Date().addingTimeInterval(1.5)
            while Date() < deadline {
                if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
    }

    /// How many samplers the Samplers tab lists. Design D (review D, J7): the Room tab has no
    /// counts any more; the tabs are the counts.
    private func samplerCountText(in app: XCUIApplication) -> String {
        segment("Samplers", in: app).tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'review.samplerRow.'"))
        XCTAssertTrue(rows.firstMatch.waitUntilExists(timeout: 5))
        let count = rows.count
        segment("Room", in: app).tap()
        return "\(count) samplers"
    }

    private func enableAirflow(in app: XCUIApplication) {
        segment("Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5))
        // A tap on the middle of a list row does not flip a switch, so tap the switch itself (task b112).
        toggle.flipSwitch()
    }

    /// A tap at the marker's projected point, through the real gesture view (the accessibility
    /// element itself does not take touches).
    private func tapMarker(_ identifier: String, in app: XCUIApplication) {
        let marker = element(identifier, in: app)
        XCTAssertTrue(marker.waitUntilExists(timeout: 5))
        marker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func replaceText(in field: XCUIElement, with text: String) {
        focus(field)
        // Task 85: on an iPhone the tap put the cursor inside the number, so the deletes left part
        // of it ("-330.5"). A tap at the field's end puts the cursor after the last digit.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let existing = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count) + text)
    }

    /// Saved as PNG files when TEST_RUNNER_REVIEW_SCREENSHOT_DIR is set, and always attached to the result bundle.
    /// The whole screen as the simulator's framebuffer holds it (portrait pixels even in landscape).
    private func capture(_ name: String, of app: XCUIApplication) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["REVIEW_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func assertNoAirflowQuantities(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(labels.isEmpty, file: file, line: line)
        for label in labels {
            XCTAssertNil(label.range(of: Self.airflowQuantityPattern, options: .regularExpression), "Found an airflow number: \(label)", file: file, line: line)
        }
    }

    // MARK: Screen and airflow

    /// The review opens on the demo room with its controls and tabs, the Room tab lists the objects
    /// (task 17), no airflow number shows anywhere before or after the airflow is on (spec §67), one
    /// switch shows the airflow at once with no alert (design D), the Detail control changes what is
    /// drawn (task 27), and the legend starts folded and stays as left for the launch (task 35).
    /// Seven tests until build 83, each a launch of its own; their checks run here in the order
    /// that keeps each one's starting state (the first ones before the airflow is on).
    func testTheReviewOpensListsObjectsAndShowsAirflowWithoutNumbers() throws {
        let app = openDemoReview()

        // The review opens.
        XCTAssertTrue(element("review.view.top", in: app).exists, "opens: Top view")
        XCTAssertTrue(element("review.view.3d", in: app).exists, "opens: 3D view")
        XCTAssertTrue(element("review.showMenu", in: app).exists, "opens: the Show menu")
        for name in ["Room", "Samplers", "Vents", "Airflow"] {
            XCTAssertTrue(segment(name, in: app).exists, "opens: the \(name) tab")
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Classroom 101", "Classroom 101")).firstMatch.waitUntilExists(timeout: 5), "opens: names the room")
        XCTAssertFalse(element("review.noScanNote", in: app).exists, "opens: the demo room has geometry")

        // Task 17: RoomPlan objects load and are drawn (read from the scene's DEBUG value, never
        // from pixels). Task b85 (the owner): the Room tab has no key of object types any more.
        let drawnObjects = element("review.debug.drawnObjects", in: app)
        XCTAssertTrue(drawnObjects.waitUntilExists(timeout: 5), "objects: the scene's value")
        for name in ["Table", "Storage"] {
            XCTAssertTrue(((drawnObjects.value as? String) ?? "").contains(name), "objects: \(name) is drawn: \(drawnObjects.value ?? "")")
        }
        XCTAssertFalse(app.staticTexts["Objects"].exists || app.staticTexts["OBJECTS"].exists, "objects: no key in the Room tab")
        XCTAssertFalse(element("review.objectLegend.Table", in: app).exists, "objects: no key in the Room tab")
        XCTAssertFalse(app.staticTexts["Detected by the room scan. Sizes and positions are approximate."].exists, "objects: design batch C cut the disclaimer (J8)")

        // No airflow numbers before the airflow is on.
        assertNoAirflowQuantities(in: app)

        // Design D (review D, J31, J4, J33): one switch shows the airflow at once, with no alert;
        // it is only in the Airflow tab, and the amount is Less, Normal, More.
        element("review.showMenu", in: app).tap()
        XCTAssertFalse(app.switches["Airflow"].waitUntilExists(timeout: 2), "show airflow: the Show menu has no airflow switch")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        enableAirflow(in: app)
        XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 15), "show airflow: the legend")
        XCTAssertFalse(app.alerts.firstMatch.exists, "show airflow: no alert before the airflow")
        XCTAssertTrue(element("review.airflowLegend", in: app).label.contains("Airflow sketch if the vents are running."), "show airflow: the legend's line")
        XCTAssertFalse(app.switches["Show streamlines"].exists, "show airflow: one switch only")
        for detail in ["Less", "Normal", "More"] {
            XCTAssertTrue(element("review.airflowDetail", in: app).buttons[detail].exists, "show airflow: \(detail)")
        }
        capture("design-d-airflow", of: app)

        // No airflow numbers with the airflow on, on every tab.
        assertNoAirflowQuantities(in: app)
        for name in ["Room", "Samplers", "Vents"] {
            segment(name, in: app).tap()
            assertNoAirflowQuantities(in: app)
        }

        // Task 27: Less draws one pathway per throw, Normal the bundles, More the bundles plus the
        // room-wide direction arrows.
        segment("Airflow", in: app).tap()
        XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 15), "detail: the legend")
        let normal = try XCTUnwrap(drawn(in: app), "detail: Normal is the default detail")
        let less = try XCTUnwrap(chooseDetail("Less", in: app, changingFrom: normal), "detail: Less")
        let more = try XCTUnwrap(chooseDetail("More", in: app, changingFrom: less), "detail: More")
        XCTAssertLessThan(less.pathways, normal.pathways, "detail: Less draws fewer pathways")
        XCTAssertEqual(normal.gridArrows, 0, "detail: Normal draws no arrows")
        XCTAssertGreaterThanOrEqual(more.pathways, normal.pathways, "detail: More draws the bundles")
        XCTAssertGreaterThan(more.gridArrows, 0, "detail: More draws the arrows")
        assertNoAirflowQuantities(in: app)

        // The pictures of each detail, from 3D and from the top. More was the last choice, so each
        // choice from Less on changes what is drawn.
        var previous: Drawn? = more
        for title in ["Less", "Normal", "More"] {
            previous = chooseDetail(title, in: app, changingFrom: previous)
            element("review.resetButton", in: app).tap()
            settle()
            capture("t27-\(title.lowercased())-perspective", of: app)
            element("review.view.top", in: app).tap()
            settle()
            capture("t27-\(title.lowercased())-top", of: app)
        }

        // The legend starts folded to the one line that it is an estimate, which always stays (task
        // 35, design D), opens on a tap, and stays as it was left for the rest of the launch.
        let legend = element("review.airflowLegend", in: app)
        let fold = element("review.airflowLegendFold", in: app)
        let folded = legend.label
        XCTAssertFalse(folded.contains(ReviewUITests.airStreamLine), "legend: starts folded: \(folded)")
        XCTAssertTrue(folded.contains("Airflow sketch if the vents are running."), "legend: \(folded)")
        fold.tap()
        XCTAssertTrue(legend.waitUntilExists(timeout: 5), "legend: still there")
        XCTAssertTrue(legend.label.contains(ReviewUITests.airStreamLine), "legend: opens: \(legend.label)")
        XCTAssertTrue(legend.label.contains("Mixing unknown"))
        XCTAssertFalse(legend.label.contains("Room air: mixed"))
        fold.tap()
        // Task 151: on an iPhone the folded legend showed a moment after the tap; read at once, the label was still
        // the open one (the screen recording ended folded).
        let foldedAgain = XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT (label CONTAINS %@)", ReviewUITests.airStreamLine), object: legend)
        XCTAssertEqual(XCTWaiter().wait(for: [foldedAgain], timeout: 5), .completed, "legend: folds again: \(legend.label)")
        // Leave the review and come back in the same launch: still folded.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openReview(in: app)
        segment("Airflow", in: app).tap()
        XCTAssertTrue(legend.waitUntilExists(timeout: 15), "legend: back in the review")
        XCTAssertFalse(legend.label.contains(ReviewUITests.airStreamLine), "legend: remembered: \(legend.label)")
        element("review.airflowLegendFold", in: app).tap()
        XCTAssertTrue(legend.label.contains(ReviewUITests.airStreamLine), "legend: opens again: \(legend.label)")
    }

    func testFailedAirflowEstimateHidesAirflowAndKeepsTheReviewWorking() {
        let app = openDemoReview(extraArguments: ["-forceAirflowFailure"])
        enableAirflow(in: app)
        let note = element("review.airflowFailureNote", in: app)
        XCTAssertTrue(note.waitUntilExists(timeout: 10))
        XCTAssertFalse(element("review.airflowLegend", in: app).exists, "The airflow layer is hidden.")
        segment("Samplers", in: app).tap()
        XCTAssertTrue(note.exists, "The note stays visible on every segment.")
        tapMarker("review.marker.AE-104", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5), "The rest of the review keeps working.")
        element("review.inspector.done", in: app).tap()
        segment("Airflow", in: app).tap()
        app.switches["review.airflowToggle"].flipSwitch()
        note.assertCloses("No failure note while airflow is off", staysGoneFor: 2)
    }

    // MARK: Camera gestures and the 3D and Top control

    private func isSelected(_ identifier: String, in app: XCUIApplication) -> Bool {
        element(identifier, in: app).isSelected
    }

    /// The 3D and Top control shows the active view and switches (task 24), Reset brings back the
    /// framing, one finger orbits, a pinch changes the distance, two fingers pan without orbiting,
    /// and orbiting in Top switches the control to 3D. Six tests until build 83, each a launch of
    /// its own; here each gesture starts from the framed view that Reset brings back (the first
    /// check of Reset shows it is the view the review opened with).
    func testTheViewControlResetAndEveryCameraGesture() throws {
        let app = openDemoReview()

        // Task 24: the control shows the active view and switches.
        XCTAssertEqual(element("review.view.3d", in: app).label, "3D view", "view control: 3D's name")
        XCTAssertEqual(element("review.view.top", in: app).label, "Top view", "view control: Top's name")
        XCTAssertTrue(isSelected("review.view.3d", in: app), "view control: 3D at first")
        XCTAssertFalse(isSelected("review.view.top", in: app), "view control: not Top at first")
        let framed = camera(in: app)
        capture("t24-view-control-3d", of: app)

        element("review.view.3d", in: app).tap()
        settle()
        XCTAssertEqual(camera(in: app), framed, "view control: tapping the active part does nothing")

        element("review.view.top", in: app).tap()
        settle()
        XCTAssertTrue(isSelected("review.view.top", in: app), "view control: Top chosen")
        XCTAssertFalse(isSelected("review.view.3d", in: app), "view control: 3D not chosen")
        XCTAssertGreaterThan(camera(in: app)["el"] ?? 0, 89, "view control: Top looks straight down")
        capture("t24-view-control-top", of: app)

        // Reset returns to the framed view of the ACTIVE mode.
        let top = camera(in: app)
        element("review.scene", in: app).pinch(withScale: 1.6, velocity: 1)
        settle()
        XCTAssertTrue(isSelected("review.view.top", in: app), "view control: zoom keeps Top")
        element("review.resetButton", in: app).tap()
        settle()
        let resetTop = camera(in: app)
        for key in ["az", "el", "dist", "tx", "ty", "tz"] {
            XCTAssertEqual(resetTop[key] ?? .nan, top[key] ?? 0, accuracy: 0.05, "view control: Reset in Top, \(key)")
        }

        element("review.view.3d", in: app).tap()
        settle()
        XCTAssertTrue(isSelected("review.view.3d", in: app), "view control: 3D chosen again")
        XCTAssertEqual(camera(in: app)["el"] ?? 0, framed["el"] ?? 0, accuracy: 0.5, "view control: 3D's height again")

        // Reset restores the framing the review opened with.
        element("review.resetButton", in: app).tap()
        settle()
        let scene = element("review.scene", in: app)
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)))
        scene.pinch(withScale: 1.8, velocity: 1)
        settle()
        XCTAssertNotEqual(camera(in: app)["az"], framed["az"], "reset: the drag turned the view")
        element("review.resetButton", in: app).tap()
        settle()
        let reset = camera(in: app)
        for key in ["az", "el", "dist", "tx", "ty", "tz"] {
            XCTAssertEqual(reset[key] ?? .nan, framed[key] ?? 0, accuracy: 0.05, "reset: \(key)")
        }

        // One finger orbits.
        var before = camera(in: app)
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        settle()
        var after = camera(in: app)
        XCTAssertGreaterThan(abs((after["az"] ?? 0) - (before["az"] ?? 0)), 5, "one finger: orbits")
        XCTAssertEqual(after["tx"] ?? 0, before["tx"] ?? 0, accuracy: 0.01, "one finger: orbit does not move the target")

        // A pinch changes the distance.
        element("review.resetButton", in: app).tap()
        settle()
        before = camera(in: app)
        scene.pinch(withScale: 2, velocity: 1)
        settle()
        after = camera(in: app)
        XCTAssertLessThan(after["dist"] ?? 0, (before["dist"] ?? 0) * 0.9, "pinch: closer")

        // Two fingers pan without orbiting.
        element("review.resetButton", in: app).tap()
        settle()
        before = camera(in: app)
        let frame = scene.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        try MultiTouchSynthesizer.drag(
            fingersAt: [CGPoint(x: center.x - 60, y: center.y), CGPoint(x: center.x + 60, y: center.y)],
            by: CGVector(dx: 160, dy: 80)
        )
        settle()
        after = camera(in: app)
        let moved = abs((after["tx"] ?? 0) - (before["tx"] ?? 0)) + abs((after["ty"] ?? 0) - (before["ty"] ?? 0)) + abs((after["tz"] ?? 0) - (before["tz"] ?? 0))
        XCTAssertGreaterThan(moved, 0.3, "two fingers: the target moved")
        XCTAssertEqual(after["az"] ?? 0, before["az"] ?? 0, accuracy: 2, "two fingers: a two-finger drag does not orbit")

        // Orbiting in Top switches the control to 3D.
        element("review.resetButton", in: app).tap()
        settle()
        element("review.view.top", in: app).tap()
        settle()
        XCTAssertTrue(isSelected("review.view.top", in: app), "orbit in Top: Top chosen")
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        settle()
        XCTAssertTrue(isSelected("review.view.3d", in: app), "orbit in Top: 3D chosen")
        XCTAssertFalse(isSelected("review.view.top", in: app), "orbit in Top: not Top")
    }

    /// Task 151 (the owner on an iPhone 13 mini): a pinch over the Apollo at the back of the demo room zooms toward
    /// it, so it comes closer and stays under the fingers. Until then every pinch zoomed toward the middle of the
    /// room, which on a small screen ended on the table top.
    func testAPinchOverASamplerZoomsTowardIt() {
        let app = openDemoReview()
        let apollo = element("review.marker.AE-105", in: app)
        XCTAssertTrue(apollo.waitUntilExists(timeout: 10))
        let start = camera(in: app)
        let startPoint = CGPoint(x: apollo.frame.midX, y: apollo.frame.midY)
        capture("t151-before-pinch", of: app)

        apollo.pinch(withScale: 2.5, velocity: 1)
        settle()
        let end = camera(in: app)
        XCTAssertLessThan(end["dist"] ?? .infinity, (start["dist"] ?? 0) * 0.6, "the pinch came closer")
        let moved = abs((end["tx"] ?? 0) - (start["tx"] ?? 0)) + abs((end["tz"] ?? 0) - (start["tz"] ?? 0))
        XCTAssertGreaterThan(moved, 0.5, "the view moved toward the Apollo, not the room's middle")
        XCTAssertTrue(apollo.exists, "the Apollo is still in view")
        let endPoint = CGPoint(x: apollo.frame.midX, y: apollo.frame.midY)
        XCTAssertLessThan(hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y), 60, "the Apollo stayed under the fingers")
        capture("t151-after-pinch", of: app)
    }

    // MARK: Tabs, markers, inspector

    /// A tap on a marker opens its inspector; in the portrait side panel Edit, Move and Delete sit in
    /// one row (design batch C, review D, J13); switching tabs after looking at a sampler is like
    /// Done; switching tabs cancels an unconfirmed move without saving. Four tests until build 83,
    /// each a launch of its own; each inspector is closed before the next step.
    func testMarkersOpenInspectorsAndSwitchingTabsClosesThem() {
        let app = openDemoReview()

        // A tap on a marker in the scene opens its inspector.
        tapMarker("review.marker.AE-104", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5), "marker tap: the inspector")
        XCTAssertTrue(app.staticTexts["Sampler: AE-104"].exists, "marker tap: AE-104's inspector")
        element("review.inspector.done", in: app).tap()
        tapMarker("review.marker.Return 1", in: app)
        XCTAssertTrue(app.staticTexts["Return vent"].waitUntilExists(timeout: 5), "marker tap: the return vent's inspector")
        element("review.inspector.done", in: app).tap()

        // Design batch C: Edit, Move and Delete in one row, one line each ("Edi t" and "Mo ve" were
        // seen before), at least 44 points high.
        for marker in ["review.marker.AE-104", "review.marker.AE-105"] {
            tapMarker(marker, in: app)
            XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5), "one row: \(marker)'s inspector")
            let buttons = ["edit", "move", "delete"].map { element("review.inspector.\($0)", in: app) }
            for button in buttons {
                XCTAssertTrue(button.exists, "one row: \(button.identifier)")
                XCTAssertGreaterThanOrEqual(button.frame.height, 44, "one row: \(button.identifier)")
            }
            XCTAssertEqual(buttons[0].frame.minY, buttons[1].frame.minY, accuracy: 1, "One row")
            XCTAssertEqual(buttons[1].frame.minY, buttons[2].frame.minY, accuracy: 1, "One row")
            XCTAssertEqual(buttons[0].frame.height, buttons[2].frame.height, accuracy: 1, "No word wrapped onto a second line")
            XCTAssertEqual(buttons[0].label, "Edit")
            XCTAssertEqual(buttons[1].label, "Move")
            XCTAssertEqual(buttons[2].label, "Delete")
            capture("c-inspector-buttons-portrait-\(marker.split(separator: ".").last ?? "")", of: app)
            element("review.inspector.done", in: app).tap()
        }

        // Switching tabs after looking at a sampler is like Done.
        segment("Samplers", in: app).tap()
        let row = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "tabs: the sampler row")
        row.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5), "tabs: the inspector")
        let before = camera(in: app)
        segment("Vents", in: app).tap()
        element("review.inspector", in: app).assertCloses("tabs: no sampler is selected any more", staysGoneFor: 2)
        XCTAssertTrue(element("review.hvacRow", in: app).waitUntilExists(timeout: 5), "tabs: the HVAC tab's overview is shown")
        XCTAssertEqual(camera(in: app), before, "tabs: the camera stays where it was")
        // Coming back, nothing is selected either.
        segment("Samplers", in: app).tap()
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "tabs: the row again")
        XCTAssertFalse(element("review.inspector", in: app).exists, "tabs: nothing selected on coming back")

        // Switching tabs cancels an unconfirmed move without saving.
        let placeBefore = row.label
        segment("Room", in: app).tap()
        tapMarker("review.marker.AE-104", in: app)
        element("review.inspector.move", in: app).tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitUntilExists(timeout: 5), "move: the banner")
        element("review.scene", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        segment("Vents", in: app).tap()
        element("review.place.banner", in: app).assertCloses("move: the ghost and banner are gone", staysGoneFor: 2)
        segment("Samplers", in: app).tap()
        XCTAssertTrue(row.waitUntilExists(timeout: 5), "move: the row")
        // AE-104 stands on the demo table top (task 35b). Design D: the row says it in words.
        XCTAssertEqual(row.label, placeBefore, "move: AE-104 stayed where it was")
        XCTAssertTrue(row.label.contains("on the table"), "move: \(row.label)")
    }

    func testEditedSamplerNotesPersist() {
        let app = openDemoReview()
        tapMarker("review.marker.AE-105", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        element("review.inspector.edit", in: app).tap()
        let notes = element("review.edit.notes", in: app)
        XCTAssertTrue(notes.waitUntilExists(timeout: 5))
        focus(notes)
        notes.typeText("Near the storage cabinet")
        element("review.edit.save", in: app).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        revealInInspector("Near the storage cabinet", in: app)

        // Leave the review and come back, so the note is read back from the store.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openReview(in: app)
        tapMarker("review.marker.AE-105", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        revealInInspector("Near the storage cabinet", in: app)
    }

    /// Design batch C (review D, J15): the edit sheet shows the position as a value, no typed X, Y, Z.
    func testTheEditSheetShowsThePositionWithoutTypedFields() {
        let app = openDemoReview(extraArguments: ["-\(TypedPositionRepairKey.value)", "NO"])
        tapMarker("review.marker.AE-104", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        element("review.inspector.edit", in: app).tap()
        XCTAssertTrue(element("review.edit.save", in: app).waitUntilExists(timeout: 5))
        let sheet = app.descendants(matching: .any).matching(identifier: "review.edit.position").firstMatch
        for _ in 0..<4 {
            guard !sheet.exists else { break }
            app.swipeUp()
        }
        XCTAssertTrue(sheet.exists, "The position shows as a value")
        XCTAssertFalse(element("review.edit.x", in: app).exists, "No typed X")
        XCTAssertFalse(app.staticTexts["Position in meters"].exists)
        XCTAssertTrue(app.staticTexts["To change where it is, tap Move in Review in 3D."].exists)
        capture("c-edit-sampler-no-typed-position", of: app)
    }

    /// For repairs, Diagnostics brings the typed fields back (`TypedPositionRepair`).
    func testTypedPositionMovesTheMarkerAndIsMarkedTypedByHand() {
        let app = openDemoReview(extraArguments: ["-\(TypedPositionRepairKey.value)", "YES"])
        let marker = element("review.marker.AE-104", in: app)
        XCTAssertTrue(marker.waitUntilExists(timeout: 5))
        let before = marker.frame
        tapMarker("review.marker.AE-104", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        // Task b108 (the owner): a sampler's rows no longer say how it was placed; that the typed position is saved
        // as typed by hand (`manualEntry`) is pinned in the package (AnnotationEditorEditFormTests).
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Demo data")).firstMatch.exists, "no placement row for a sampler")
        element("review.inspector", in: app).swipeDown()
        element("review.inspector", in: app).swipeDown()
        element("review.inspector.edit", in: app).tap()
        let xField = element("review.edit.x", in: app)
        XCTAssertTrue(xField.waitUntilExists(timeout: 5))
        replaceText(in: xField, with: "-3")
        XCTAssertEqual(xField.value as? String, "-3", "the typed X")
        element("review.edit.save", in: app).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        revealInInspector("X -3.00 m, Y 1.12 m, Z 0.10 m", in: app)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Placed in 3D")).firstMatch.exists, "no placement row for a sampler")
        settle()
        XCTAssertGreaterThan(abs(marker.frame.midX - before.midX) + abs(marker.frame.midY - before.midY), 30, "The marker moved on screen.")
    }

    func testDeleteAsksFirstAndRemovesTheSampler() {
        let app = openDemoReview()
        XCTAssertTrue(samplerCountText(in: app).contains("2"))
        tapMarker("review.marker.AE-105", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        // Task 85: on an iPhone's small model the markers stand close, and the tap through the
        // scene can pick the neighbour; then AE-105 is chosen from the list instead.
        if !app.staticTexts["Sampler: AE-105"].waitUntilExists(timeout: 2) {
            element("review.inspector.done", in: app).tap()
            segment("Samplers", in: app).tap()
            element("review.samplerRow.AE-105", in: app).tap()
            XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
            XCTAssertTrue(app.staticTexts["Sampler: AE-105"].waitUntilExists(timeout: 5))
        }
        element("review.inspector.delete", in: app).tap()
        let confirm = app.buttons["Delete Sampler"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        XCTAssertTrue(element("review.marker.AE-105", in: app).exists, "Nothing is deleted before confirming.")
        confirm.tap()
        element("review.inspector", in: app).assertCloses("delete: the inspector closes", staysGoneFor: 2)
        // Task 85: the marker goes once the room is saved, a moment later on a slow run.
        XCTAssertTrue(QuickWait.until(NSPredicate(format: "exists == false"), on: element("review.marker.AE-105", in: app), timeout: 5), "the marker is still there")
        segment("Samplers", in: app).tap()
        XCTAssertTrue(element("review.samplerRow.AE-104", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(element("review.samplerRow.AE-105", in: app).exists)
        segment("Room", in: app).tap()
        let count = samplerCountText(in: app)
        XCTAssertTrue(count.contains("1") && !count.contains("2"), "The room summary shows one sampler: \(count)")
    }

    // MARK: Screenshots for review by eye

    // MARK: Task 27 airflow detail

    /// What the scene draws, from the DEBUG accessibility value of the airflow legend:
    /// "pathways=N gridArrows=M".
    private struct Drawn: Equatable {
        var pathways: Int
        var gridArrows: Int
    }

    private func drawn(in app: XCUIApplication) -> Drawn? {
        let text = (element("review.airflowLegend", in: app).value as? String) ?? ""
        func number(_ key: String) -> Int? {
            guard let range = text.range(of: key + #"=\d+"#, options: .regularExpression) else { return nil }
            return Int(text[range].dropFirst(key.count + 1))
        }
        guard let pathways = number("pathways"), let gridArrows = number("gridArrows") else { return nil }
        return Drawn(pathways: pathways, gridArrows: gridArrows)
    }

    /// Picks a Detail level and waits until what is drawn differs from `previous`.
    private func chooseDetail(_ title: String, in app: XCUIApplication, changingFrom previous: Drawn?) -> Drawn? {
        let control = app.segmentedControls["review.airflowDetail"]
        XCTAssertTrue(control.waitUntilExists(timeout: 5))
        control.buttons[title].tap()
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let now = drawn(in: app), now != previous { return now }
            usleep(200_000)
        }
        return drawn(in: app)
    }

    private static let airStreamLine = "Air from a supply"
}

/// The defaults key of the Diagnostics repair switch (`TypedPositionRepair.storageKey` in the package).
enum TypedPositionRepairKey {
    static let value = "diagnostics.typedPositions"
}
