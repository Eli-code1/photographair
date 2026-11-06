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
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"] + extraArguments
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
        // A tap on the middle of a list row does not flip a switch, so tap the switch itself at the trailing edge.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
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

    func testReviewOpensForDemoRoom() {
        let app = openDemoReview()
        XCTAssertTrue(element("review.view.top", in: app).exists)
        XCTAssertTrue(element("review.view.3d", in: app).exists)
        XCTAssertTrue(element("review.showMenu", in: app).exists)
        for name in ["Room", "Samplers", "Vents", "Airflow"] {
            XCTAssertTrue(segment(name, in: app).exists, name)
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Classroom 101", "Classroom 101")).firstMatch.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("review.noScanNote", in: app).exists, "The demo room has geometry.")
    }

    /// Design D (review D, J31, J4, J33): one switch shows the airflow at once, with no alert;
    /// it is only in the Airflow tab, and the amount is Less, Normal, More.
    func testShowAirflowShowsItAtOnceWithoutAnAlert() {
        let app = openDemoReview()
        element("review.showMenu", in: app).tap()
        XCTAssertFalse(app.switches["Airflow"].waitUntilExists(timeout: 2), "the Show menu has no airflow switch")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        enableAirflow(in: app)
        XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 15))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert before the airflow")
        XCTAssertTrue(element("review.airflowLegend", in: app).label.contains("Estimated air movement."))
        XCTAssertFalse(app.switches["Show streamlines"].exists, "one switch only")
        for detail in ["Less", "Normal", "More"] {
            XCTAssertTrue(element("review.airflowDetail", in: app).buttons[detail].exists, detail)
        }
        capture("design-d-airflow", of: app)
    }

    func testNoAirflowNumbersAnywhereOnTheReviewScreen() {
        let app = openDemoReview()
        assertNoAirflowQuantities(in: app)
        enableAirflow(in: app)
        XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 15))
        assertNoAirflowQuantities(in: app)
        for name in ["Room", "Samplers", "Vents"] {
            segment(name, in: app).tap()
            assertNoAirflowQuantities(in: app)
        }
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
        app.switches["review.airflowToggle"].coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertFalse(note.waitUntilExists(timeout: 2), "No failure note while airflow is off.")
    }

    /// Task 17: RoomPlan objects are listed with their icon, name, and count, with the scan caveat.
    func testRoomPanelListsDetectedObjects() {
        let app = openDemoReview()
        // Design D (review D, J7): the objects show in the Room tab's one plain list.
        for name in ["Table", "Storage"] {
            let row = element("review.objectLegend.\(name)", in: app)
            for _ in 0..<3 {
                guard !row.exists else { break }
                element("review.roomPanel", in: app).swipeUp()
            }
            XCTAssertTrue(row.waitUntilExists(timeout: 5), name)
        }
        XCTAssertTrue(app.staticTexts["Objects"].exists || app.staticTexts["OBJECTS"].exists)
        XCTAssertFalse(app.staticTexts["Detected by the room scan. Sizes and positions are approximate."].exists, "Design batch C: the disclaimer is cut (J8)")
    }

    // MARK: Camera gestures

    func testOneFingerDragOrbits() {
        let app = openDemoReview()
        let before = camera(in: app)
        let scene = element("review.scene", in: app)
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        settle()
        let after = camera(in: app)
        XCTAssertGreaterThan(abs((after["az"] ?? 0) - (before["az"] ?? 0)), 5)
        XCTAssertEqual(after["tx"] ?? 0, before["tx"] ?? 0, accuracy: 0.01, "Orbit does not move the target.")
    }

    func testPinchChangesDistance() {
        let app = openDemoReview()
        let before = camera(in: app)
        element("review.scene", in: app).pinch(withScale: 2, velocity: 1)
        settle()
        let after = camera(in: app)
        XCTAssertLessThan(after["dist"] ?? 0, (before["dist"] ?? 0) * 0.9)
    }

    func testTwoFingerDragPansWithoutOrbiting() throws {
        let app = openDemoReview()
        let before = camera(in: app)
        let frame = element("review.scene", in: app).frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        try MultiTouchSynthesizer.drag(
            fingersAt: [CGPoint(x: center.x - 60, y: center.y), CGPoint(x: center.x + 60, y: center.y)],
            by: CGVector(dx: 160, dy: 80)
        )
        settle()
        let after = camera(in: app)
        let moved = abs((after["tx"] ?? 0) - (before["tx"] ?? 0)) + abs((after["ty"] ?? 0) - (before["ty"] ?? 0)) + abs((after["tz"] ?? 0) - (before["tz"] ?? 0))
        XCTAssertGreaterThan(moved, 0.3, "The target moved.")
        XCTAssertEqual(after["az"] ?? 0, before["az"] ?? 0, accuracy: 2, "A two-finger drag does not orbit.")
    }

    func testResetRestoresTheFraming() {
        let app = openDemoReview()
        let framed = camera(in: app)
        let scene = element("review.scene", in: app)
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7)))
        scene.pinch(withScale: 1.8, velocity: 1)
        settle()
        XCTAssertNotEqual(camera(in: app)["az"], framed["az"])
        element("review.resetButton", in: app).tap()
        settle()
        let reset = camera(in: app)
        for key in ["az", "el", "dist", "tx", "ty", "tz"] {
            XCTAssertEqual(reset[key] ?? .nan, framed[key] ?? 0, accuracy: 0.05, key)
        }
    }

    // MARK: 3D and Top control

    private func isSelected(_ identifier: String, in app: XCUIApplication) -> Bool {
        element(identifier, in: app).isSelected
    }

    func testViewControlShowsTheActiveViewAndSwitches() {
        let app = openDemoReview()
        XCTAssertEqual(element("review.view.3d", in: app).label, "3D view")
        XCTAssertEqual(element("review.view.top", in: app).label, "Top view")
        XCTAssertTrue(isSelected("review.view.3d", in: app))
        XCTAssertFalse(isSelected("review.view.top", in: app))
        let framed = camera(in: app)
        capture("t24-view-control-3d", of: app)

        element("review.view.3d", in: app).tap()
        settle()
        XCTAssertEqual(camera(in: app), framed, "Tapping the active part does nothing")

        element("review.view.top", in: app).tap()
        settle()
        XCTAssertTrue(isSelected("review.view.top", in: app))
        XCTAssertFalse(isSelected("review.view.3d", in: app))
        XCTAssertGreaterThan(camera(in: app)["el"] ?? 0, 89)
        capture("t24-view-control-top", of: app)

        // Reset returns to the framed view of the ACTIVE mode.
        let top = camera(in: app)
        let scene = element("review.scene", in: app)
        scene.pinch(withScale: 1.6, velocity: 1)
        settle()
        XCTAssertTrue(isSelected("review.view.top", in: app), "Zoom keeps Top")
        element("review.resetButton", in: app).tap()
        settle()
        let reset = camera(in: app)
        for key in ["az", "el", "dist", "tx", "ty", "tz"] {
            XCTAssertEqual(reset[key] ?? .nan, top[key] ?? 0, accuracy: 0.05, key)
        }

        element("review.view.3d", in: app).tap()
        settle()
        XCTAssertTrue(isSelected("review.view.3d", in: app))
        XCTAssertEqual(camera(in: app)["el"] ?? 0, framed["el"] ?? 0, accuracy: 0.5)
    }

    func testOrbitingInTopSwitchesTheControlTo3D() {
        let app = openDemoReview()
        element("review.view.top", in: app).tap()
        settle()
        XCTAssertTrue(isSelected("review.view.top", in: app))
        let scene = element("review.scene", in: app)
        scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)))
        settle()
        XCTAssertTrue(isSelected("review.view.3d", in: app))
        XCTAssertFalse(isSelected("review.view.top", in: app))
    }

    // MARK: Tabs

    func testSwitchingTabsAfterLookingAtASamplerIsLikeDone() {
        let app = openDemoReview()
        segment("Samplers", in: app).tap()
        let row = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        row.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        let before = camera(in: app)

        segment("Vents", in: app).tap()
        XCTAssertFalse(element("review.inspector", in: app).waitUntilExists(timeout: 2), "No sampler is selected any more")
        XCTAssertTrue(element("review.hvacRow", in: app).waitUntilExists(timeout: 5), "The HVAC tab's overview is shown")
        XCTAssertEqual(camera(in: app), before, "The camera stays where it was")

        // Coming back, nothing is selected either.
        segment("Samplers", in: app).tap()
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        XCTAssertFalse(element("review.inspector", in: app).exists)
    }

    func testSwitchingTabsCancelsAnUnconfirmedMoveWithoutSaving() {
        let app = openDemoReview()
        segment("Samplers", in: app).tap()
        let before = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(before.waitUntilExists(timeout: 5))
        let placeBefore = before.label
        segment("Room", in: app).tap()
        tapMarker("review.marker.AE-104", in: app)
        element("review.inspector.move", in: app).tap()
        XCTAssertTrue(element("review.place.banner", in: app).waitUntilExists(timeout: 5))
        element("review.scene", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        segment("Vents", in: app).tap()
        XCTAssertFalse(element("review.place.banner", in: app).waitUntilExists(timeout: 2), "The ghost and banner are gone")
        segment("Samplers", in: app).tap()
        let row = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        // AE-104 stands on the demo table top (task 35b). Design D: the row says it in words.
        XCTAssertEqual(row.label, placeBefore, "AE-104 stayed where it was")
        XCTAssertTrue(row.label.contains("on the table"), row.label)
    }

    // MARK: Markers, inspector, editing

    func testTappingAMarkerInTheSceneOpensItsInspector() {
        let app = openDemoReview()
        tapMarker("review.marker.AE-104", in: app)
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sampler AE-104"].exists)
        element("review.inspector.done", in: app).tap()
        tapMarker("review.marker.Return 1", in: app)
        XCTAssertTrue(app.staticTexts["Return vent"].waitUntilExists(timeout: 5))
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

    /// Design batch C (review D, J13): in the portrait side panel Edit, Move and Delete sit in one row,
    /// one line each ("Edi t" and "Mo ve" were seen before), at least 44 points high.
    func testTheInspectorButtonsStayInOneRowInPortrait() {
        let app = openDemoReview()
        for marker in ["review.marker.AE-104", "review.marker.AE-105"] {
            tapMarker(marker, in: app)
            XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
            let buttons = ["edit", "move", "delete"].map { element("review.inspector.\($0)", in: app) }
            for button in buttons {
                XCTAssertTrue(button.exists)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44, button.identifier)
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
        revealInInspector("Demo data", in: app)
        element("review.inspector", in: app).swipeDown()
        element("review.inspector", in: app).swipeDown()
        element("review.inspector.edit", in: app).tap()
        let xField = element("review.edit.x", in: app)
        XCTAssertTrue(xField.waitUntilExists(timeout: 5))
        replaceText(in: xField, with: "-3")
        XCTAssertEqual(xField.value as? String, "-3", "the typed X")
        element("review.edit.save", in: app).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        // Position is near the top of the list and Placement further down, so check them in that order.
        revealInInspector("X -3.00 m, Y 1.12 m, Z 0.10 m", in: app)
        revealInInspector("Placed in 3D", in: app)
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
        if !app.staticTexts["Sampler AE-105"].waitUntilExists(timeout: 2) {
            element("review.inspector.done", in: app).tap()
            segment("Samplers", in: app).tap()
            element("review.samplerRow.AE-105", in: app).tap()
            XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
            XCTAssertTrue(app.staticTexts["Sampler AE-105"].waitUntilExists(timeout: 5))
        }
        element("review.inspector.delete", in: app).tap()
        let confirm = app.buttons["Delete Sampler"].firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        XCTAssertTrue(element("review.marker.AE-105", in: app).exists, "Nothing is deleted before confirming.")
        confirm.tap()
        XCTAssertFalse(element("review.inspector", in: app).waitUntilExists(timeout: 2))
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

    func testCaptureScreens() {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            let prefix = orientation == .portrait ? "v2-portrait" : "v2-landscape"
            let app = openDemoReview()
            // Rotating with the review open also exercises re-framing on a viewport change.
            XCUIDevice.shared.orientation = orientation
            sleep(2)
            capture("\(prefix)-perspective", of: app)
            element("review.view.top", in: app).tap()
            settle()
            capture("\(prefix)-top", of: app)
            element("review.resetButton", in: app).tap()
            tapMarker("review.marker.AE-104", in: app)
            XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
            settle()
            capture("\(prefix)-sampler-inspector", of: app)
            element("review.inspector.done", in: app).tap()
            enableAirflow(in: app)
                XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 15))
            settle()
            capture("\(prefix)-airflow", of: app)
            app.terminate()
        }
    }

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

    private func openDemoAirflow() -> XCUIApplication {
        let app = openDemoReview()
        enableAirflow(in: app)
        XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 15))
        return app
    }

    /// Less draws one pathway per throw, Normal the bundles, More the bundles plus the room-wide direction arrows.
    func testDetailControlChangesWhatIsDrawn() throws {
        let app = openDemoAirflow()
        let normal = try XCTUnwrap(drawn(in: app), "Normal is the default detail")
        let less = try XCTUnwrap(chooseDetail("Less", in: app, changingFrom: normal))
        let more = try XCTUnwrap(chooseDetail("More", in: app, changingFrom: less))
        XCTAssertLessThan(less.pathways, normal.pathways)
        XCTAssertEqual(normal.gridArrows, 0)
        XCTAssertGreaterThanOrEqual(more.pathways, normal.pathways)
        XCTAssertGreaterThan(more.gridArrows, 0)
        assertNoAirflowQuantities(in: app)
    }

    /// The legend starts folded to the one line that it is an estimate, which always stays (task 35, design D),
    /// opens on a tap, and stays as it was left for the rest of the launch.
    func testAirflowLegendFoldsAndIsRememberedForTheLaunch() {
        let app = openDemoAirflow()
        let legend = element("review.airflowLegend", in: app)
        let fold = element("review.airflowLegendFold", in: app)
        let folded = legend.label
        XCTAssertFalse(folded.contains(ReviewUITests.airStreamLine), "starts folded: \(folded)")
        XCTAssertTrue(folded.contains("Estimated air movement."), folded)

        fold.tap()
        XCTAssertTrue(legend.waitUntilExists(timeout: 5))
        XCTAssertTrue(legend.label.contains(ReviewUITests.airStreamLine), "opens: \(legend.label)")
        fold.tap()
        XCTAssertFalse(legend.label.contains(ReviewUITests.airStreamLine), "folds again: \(legend.label)")

        // Leave the review and come back in the same launch: still folded.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openReview(in: app)
        segment("Airflow", in: app).tap()
        XCTAssertTrue(legend.waitUntilExists(timeout: 15))
        XCTAssertFalse(legend.label.contains(ReviewUITests.airStreamLine), "remembered: \(legend.label)")

        element("review.airflowLegendFold", in: app).tap()
        XCTAssertTrue(legend.label.contains(ReviewUITests.airStreamLine), "opens again: \(legend.label)")
    }

    private static let airStreamLine = "Air from a supply"

    func testCaptureAirflowDetailScreens() {
        let app = openDemoAirflow()
        var previous = drawn(in: app)
        for title in ["Less", "Normal", "More"] {
            // Normal is the default, so Less first means every choice changes what is drawn.
            previous = chooseDetail(title, in: app, changingFrom: previous)
            element("review.resetButton", in: app).tap()
            settle()
            capture("t27-\(title.lowercased())-perspective", of: app)
            element("review.view.top", in: app).tap()
            settle()
            capture("t27-\(title.lowercased())-top", of: app)
        }
    }
}

/// The defaults key of the Diagnostics repair switch (`TypedPositionRepair.storageKey` in the package).
enum TypedPositionRepairKey {
    static let value = "diagnostics.typedPositions"
}
