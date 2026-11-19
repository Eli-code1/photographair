import XCTest

/// Design batch D (review D, ranks 8 to 11): the short vent form with three answers in the camera
/// screen and in the 3D review, airflow with one switch, the camera toolbar, and the 3D review's
/// lists in words. Portrait, iPad. Pictures go to DESIGN_D_SCREENSHOT_DIR when it is set.
@MainActor
final class DesignDUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let directory = ProcessInfo.processInfo.environment["DESIGN_D_SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func openHarness() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-annotateFormHarness"]
        app.launch()
        XCTAssertTrue(element("harness.hvacForm", in: app).waitUntilExists(timeout: 15))
        return app
    }

    private func openDemoReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitUntilExists(timeout: 15))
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

    // MARK: Point 1, the vent form

    /// The camera screen's vent form: three tiles, More folded, the size as a value with Change,
    /// Direction folded, and Notes on the first view of the sheet. Then the camera toolbar holds
    /// Sampler, Vent, Photo and Possible Vents in that order, with Measure under More.
    func testTheCameraVentFormIsShortAndTheToolbarHoldsItsFourTools() {
        let app = openHarness()
        element("harness.hvacForm", in: app).tap()
        let notes = element("annotate.hvac.notes", in: app)
        XCTAssertTrue(notes.waitUntilExists(timeout: 10))
        XCTAssertTrue(notes.isHittable, "Notes is on the first view")
        for answer in ["airComesOut", "airGoesIn", "cannotTell"] {
            XCTAssertTrue(element("annotate.hvac.answer.\(answer)", in: app).exists, answer)
        }
        XCTAssertFalse(element("annotate.hvac.moreTypes", in: app).exists, "More is folded")
        XCTAssertEqual(element("annotate.hvac.measuredSize", in: app).label, "Not known")
        XCTAssertEqual(element("annotate.hvac.size.change", in: app).label, "Change")
        XCTAssertFalse(element("annotate.hvac.sizeNotKnown", in: app).exists, "the sliders are folded")
        XCTAssertEqual(element("annotate.hvac.direction.value", in: app).label, "Not sure")
        XCTAssertFalse(element("annotate.hvac.direction.toOneSide", in: app).exists, "Direction is folded")
        save("d-camera-vent-form", app)

        element("annotate.hvac.size.change", in: app).tap()
        XCTAssertTrue(element("annotate.hvac.sizeNotKnown", in: app).waitUntilExists(timeout: 5))
        XCTAssertEqual(element("annotate.hvac.size.change", in: app).label, "Done")
        save("d-camera-vent-form-change", app)
        element("annotate.hvac.size.change", in: app).tap()
        let row = element("annotate.hvac.direction.row", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        row.tap()
        XCTAssertEqual(row.value as? String, "open")
        let choice = element("annotate.hvac.direction.toOneSide", in: app)
        for _ in 0..<4 {
            guard !choice.exists else { break }
            app.swipeUp()
        }
        XCTAssertTrue(choice.waitUntilExists(timeout: 5))
        save("d-camera-vent-form-direction", app)

        // Point 3, the camera toolbar, once the form is closed (a test of its own until build 83).
        element("annotate.form.cancel", in: app).tap()
        XCTAssertTrue(notes.waitUntilGone(timeout: 10), "toolbar: the vent form closed")
        let tools = ["annotate.tool.sampler", "annotate.tool.hvac", "annotate.tool.photo", "annotate.tool.hvacCandidates", "annotate.tool.more"]
        let frames = tools.map { element($0, in: app).frame }
        for (tool, frame) in zip(tools, frames) {
            XCTAssertTrue(element(tool, in: app).exists, tool)
            XCTAssertFalse(frame.isEmpty, tool)
        }
        XCTAssertEqual(frames.map(\.minX), frames.map(\.minX).sorted(), "in this order from left to right")
        XCTAssertTrue(element("annotate.tool.hvacCandidates", in: app).label.hasPrefix("Possible Vents"))
        XCTAssertFalse(element("annotate.tool.measure", in: app).exists, "Measure is under More")
        XCTAssertFalse(element("annotate.autosaveNote", in: app).exists, "no standing saved line")
        XCTAssertFalse(app.buttons["Reference Point"].exists)
        save("d-camera-toolbar", app)
        element("annotate.tool.more", in: app).tap()
        XCTAssertTrue(element("annotate.tool.measure", in: app).waitUntilExists(timeout: 5))
        XCTAssertFalse(app.buttons["Reference Point"].exists, "the Reference Point tool is gone")
        save("d-camera-toolbar-more", app)
    }

    /// A measured outline is the size row's value, with its note and Change.
    func testAMeasuredOutlineIsTheSizeValue() {
        let app = openHarness()
        element("harness.outlineFound", in: app).tap()
        element("harness.hvacForm", in: app).tap()
        let looksRight = element("annotate.outline.looksRight", in: app)
        XCTAssertTrue(looksRight.waitUntilExists(timeout: 8))
        looksRight.tap()
        let value = element("annotate.hvac.measuredSize", in: app)
        XCTAssertTrue(value.waitUntilExists(timeout: 5))
        XCTAssertEqual(value.label, "40 × 20 cm")
        XCTAssertTrue(element("annotate.hvac.sizeMeasured", in: app).exists)
        XCTAssertTrue(element("annotate.hvac.notes", in: app).isHittable)
        save("d-camera-vent-form-measured", app)
    }

    /// The 3D review's Add a Vent asks the three answers, and its form has the tiles and More.
    func testTheReviewAddAVentAsksTheThreeAnswersAndItsFormHasMore() {
        let app = openDemoReview()
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        for answer in ["Air comes out", "Air goes in", "Not sure"] {
            XCTAssertTrue(app.buttons[answer].waitUntilExists(timeout: 5), answer)
        }
        XCTAssertFalse(app.buttons["Exhaust Air"].exists || app.buttons["Exhaust"].exists, "no fourth type in the menu")
        save("d-review-add-a-vent", app)
        app.buttons["Air comes out"].tap()
        element("review.debug.lookUpFromInside", in: app).tap()
        let probe = element("review.probe.ceiling", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5))
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        element("review.place.confirm", in: app).tap()
        let saveButton = element("review.place.hvac.save", in: app)
        XCTAssertTrue(saveButton.waitUntilExists(timeout: 5))
        XCTAssertTrue(element("review.place.hvac.answer.airComesOut", in: app).isSelected, "the menu's answer is chosen")
        XCTAssertTrue(element("review.place.hvac.more", in: app).exists, "More is there")
        XCTAssertEqual(element("review.place.hvac.measuredSize", in: app).label, "Not known")
        XCTAssertTrue(element("review.place.hvac.direction.row", in: app).exists)
        XCTAssertTrue(element("review.place.hvac.notes", in: app).isHittable)
        save("d-review-vent-form", app)
        element("review.place.hvac.more", in: app).tap()
        let types = element("review.place.hvac.moreTypes", in: app)
        XCTAssertTrue(types.waitUntilExists(timeout: 5))
        types.buttons["Exhaust Air"].tap()
        XCTAssertTrue(element("review.place.hvac.answer.airGoesIn", in: app).isSelected, "Exhaust says air goes in")
        save("d-review-vent-form-more", app)
        saveButton.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 10))
    }

    // MARK: Point 4, the 3D review's lists

    /// Point 4: the 3D review's lists say type and place in words, and Back leads to the room. Then,
    /// in the review opened again, point 2: airflow has one switch, one line and three amounts (a
    /// test of its own until build 83).
    func testTheReviewListsSayTypeAndPlaceInWordsAndAirflowHasOneSwitch() {
        let app = openDemoReview()
        XCTAssertTrue(app.navigationBars["Classroom 101"].waitUntilExists(timeout: 5), "the title is the room's name")
        XCTAssertFalse(app.navigationBars.buttons["Close"].exists, "the standard Back, no Close")
        XCTAssertTrue(element("review.room.sizeLine", in: app).exists)
        // Task b85 (the owner): no key of object types in the Room tab; the table is still drawn.
        XCTAssertFalse(element("review.objectLegend.Table", in: app).exists, "no Objects key")
        XCTAssertTrue(((element("review.debug.drawnObjects", in: app).value as? String) ?? "").contains("Table"), "the table is drawn")
        XCTAssertFalse(element("review.room.countsGroup", in: app).exists, "no Samplers and vents group")
        save("d-review-room-tab", app)

        element("review.segment.Samplers", in: app).tap()
        let row = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 5))
        XCTAssertFalse(row.label.contains("X "), row.label)
        XCTAssertTrue(row.label.contains("AerosolSense"), row.label)
        save("d-review-samplers", app)

        element("review.segment.Vents", in: app).tap()
        let vent = element("review.hvacRow", in: app)
        XCTAssertTrue(vent.waitUntilExists(timeout: 5))
        XCTAssertFalse(vent.label.contains("X "), vent.label)
        XCTAssertTrue(vent.label.contains("On the ceiling") || vent.label.contains("wall") || vent.label.contains("floor"), vent.label)
        save("d-review-vents", app)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 5), "Back leads to the room")

        // Point 2, airflow.
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10), "airflow: the review again")
        element("review.segment.Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5))
        XCTAssertEqual(toggle.label, "Show airflow")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let legend = element("review.airflowLegend", in: app)
        XCTAssertTrue(legend.waitUntilExists(timeout: 15))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no alert first")
        XCTAssertTrue(legend.label.hasPrefix("Estimated air movement."), legend.label)
        XCTAssertFalse(app.switches["Show streamlines"].exists, "one switch in the panel")
        save("d-airflow-panel", app)
    }
}
