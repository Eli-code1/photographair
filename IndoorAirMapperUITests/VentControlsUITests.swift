import XCTest

/// Task 29: the way a vent blows is picked from plain choices and a side dial, and its size is set
/// with sliders. Both are saved and read back when the vent is opened again.
@MainActor
final class VentControlsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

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
        XCTAssertTrue(element("review.marker.Supply 1", in: app).waitUntilExists(timeout: 10))
    }

    /// Opens the edit sheet of the first supply, through the marker in the scene and the inspector.
    private func editSupply(in app: XCUIApplication) {
        let marker = element("review.marker.Supply 1", in: app)
        XCTAssertTrue(marker.waitUntilExists(timeout: 5))
        marker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitUntilExists(timeout: 5))
        element("review.inspector.edit", in: app).tap()
        XCTAssertTrue(element("review.edit.save", in: app).waitUntilExists(timeout: 5))
    }

    /// Scrolls the edit form until the element can be tapped.
    private func reveal(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(identifier, in: app)
        // Each look at the form reads the whole screen (most of a second here), so the target is
        // looked at once per drag, and the Save button only when a drag is needed (build 83).
        var reached = target.exists && target.isHittable
        var drags = 0
        while !reached && drags < 12 {
            // Short drags without momentum, started in the sheet's left margin: a drag that starts on
            // the dial turns the dial, and one on a slider moves it, instead of scrolling the form.
            // The vent form is a centered sheet narrower than the window, so the margin is found from
            // the Save button (the sheet is centered, Save sits at its right edge).
            let editSave = element("review.edit.save", in: app)
            let save = editSave.exists ? editSave : element("review.place.hvac.save", in: app)
            let window = app.windows.firstMatch.frame
            let sheetLeft = save.exists ? 2 * window.midX - save.frame.maxX : window.minX
            let x = (sheetLeft + 20 - window.minX) / window.width
            let isAbove = target.exists && target.frame.maxY < window.midY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: isAbove ? 0.4 : 0.7))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: isAbove ? 0.6 : 0.5))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            drags += 1
            reached = target.exists && target.isHittable
        }
        XCTAssertTrue(reached, "\(identifier) cannot be reached", file: file, line: line)
        return target
    }

    private func label(_ identifier: String, in app: XCUIApplication) -> String {
        element(identifier, in: app).label
    }

    /// Every wall label of the dial is clear of every position of the dial.
    private func assertDialLabelsClearOfPositions(prefix: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let dots = ["Top", "Top right", "Right", "Bottom right", "Bottom", "Bottom left", "Left", "Top left"]
            .map { element("\(prefix).dial.\($0)", in: app).frame }
        var labels = 0
        for index in 0..<4 {
            let label = element("\(prefix).dial.label.\(index)", in: app)
            guard label.exists else { continue }
            labels += 1
            // One look at the label's frame (each look reads the whole screen), checked against every position.
            let frame = label.frame
            for dot in dots {
                XCTAssertFalse(frame.intersects(dot), "label \(label.label) \(frame) covers a position \(dot)", file: file, line: line)
            }
        }
        XCTAssertGreaterThan(labels, 0, "the dial shows the room's walls", file: file, line: line)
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

    func testDirectionAndSizeArePickedSavedAndReadBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        openReview(in: app)
        editSupply(in: app)

        // The demo supply is a four way diffuser on the ceiling.
        XCTAssertEqual(label("review.edit.direction.current", in: app), "To all sides")
        capture("t29-01-edit-sheet")

        reveal("review.edit.direction.toOneSide", in: app).tap()
        XCTAssertEqual(label("review.edit.direction.current", in: app), "To one side")
        let rightSide = reveal("review.edit.dial.Right", in: app)
        rightSide.tap()
        XCTAssertTrue(rightSide.isSelected)
        capture("t29-02-one-side-dial")

        // The demo supply is 61 x 61 cm: the size is known, so the sliders are shown.
        let notKnown = reveal("review.edit.sizeNotKnown", in: app)
        XCTAssertEqual(notKnown.value as? String, "0")
        XCTAssertEqual(reveal("review.edit.width.value", in: app).label, "61 cm")
        // Reveal the row under the slider first: a slider cut off at the bottom of the sheet takes its drag beside the form.
        _ = reveal("review.edit.height.slider", in: app)
        let slider = reveal("review.edit.width.slider", in: app)
        sleep(1) // let the form settle after scrolling, or the drag on the slider can be lost
        slider.adjust(toNormalizedSliderPosition: 0.3)
        let slid = reveal("review.edit.width.value", in: app).label
        XCTAssertTrue(slid.hasSuffix(" cm"), slid)
        let slidCentimeters = Int(slid.dropLast(3)) ?? -1
        XCTAssertNotEqual(slidCentimeters, 61, "The slider moved the width off its starting value.")
        reveal("review.edit.width.plus", in: app).tap()
        let widthText = "\(slidCentimeters + 1) cm"
        XCTAssertEqual(reveal("review.edit.width.value", in: app).label, widthText)
        XCTAssertEqual(slider.value as? String, "\(slidCentimeters + 1) centimeters")
        capture("t29-03-size-sliders")

        // A tap beside the form leaves it open, with what was changed still there.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(element("review.edit.save", in: app).waitUntilExists(timeout: 3), "A tap beside the form must not close it.")
        XCTAssertEqual(reveal("review.edit.width.value", in: app).label, widthText)

        element("review.edit.save", in: app).tap()
        XCTAssertFalse(element("review.edit.save", in: app).waitUntilExists(timeout: 3), "The sheet closes after saving.")

        // Leave the review and come back, so everything is read back from the store.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openReview(in: app)
        editSupply(in: app)
        XCTAssertEqual(label("review.edit.direction.current", in: app), "To one side")
        XCTAssertTrue(reveal("review.edit.dial.Right", in: app).isSelected)
        XCTAssertEqual(reveal("review.edit.width.value", in: app).label, widthText)
        XCTAssertEqual(reveal("review.edit.height.value", in: app).label, "61 cm", "The untouched height is kept.")
        capture("t29-04-reopened")
    }

    /// Fix round 1: a supply placed with "Place Here" gets its direction from the same control.
    func testASupplyPlacedOnTheRoomModelGetsItsDirectionFromTheControl() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes"]
        app.launch()
        openReview(in: app)
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        let supply = app.buttons["Air comes out"]
        XCTAssertTrue(supply.waitUntilExists(timeout: 5))
        supply.tap()
        element("review.debug.lookUpFromInside", in: app).tap()
        let probe = element("review.probe.ceiling", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5))
        probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        element("review.place.confirm", in: app).tap()
        let save = element("review.place.hvac.save", in: app)
        XCTAssertTrue(save.waitUntilExists(timeout: 5))

        XCTAssertFalse(app.staticTexts["Approximate discharge pattern"].exists, "the old picker is gone")
        XCTAssertEqual(label("review.place.hvac.direction.value", in: app), "Not sure", "a new vent starts on Not sure")
        capture("t29b-01-place-here-form")
        // Design D: Direction is one folded row.
        reveal("review.place.hvac.direction.row", in: app).tap()
        reveal("review.place.hvac.direction.toOneSide", in: app).tap()
        let left = reveal("review.place.hvac.dial.Left", in: app)
        left.tap()
        XCTAssertTrue(left.isSelected)
        assertDialLabelsClearOfPositions(prefix: "review.place.hvac", in: app)
        capture("t29b-02-place-here-one-side")
        save.tap()
        XCTAssertFalse(save.waitUntilExists(timeout: 3), "the form closes after saving")

        // The new vent is selected: its edit sheet opens on the choice and side made when placing it.
        let edit = element("review.inspector.edit", in: app)
        XCTAssertTrue(edit.waitUntilExists(timeout: 5))
        edit.tap()
        XCTAssertTrue(element("review.edit.save", in: app).waitUntilExists(timeout: 5))
        XCTAssertEqual(label("review.edit.direction.current", in: app), "To one side")
        XCTAssertTrue(reveal("review.edit.dial.Left", in: app).isSelected)
        capture("t29b-03-placed-vent-reopened")
    }

    /// Round 2: at the largest text size the labels still sit outside the walls, clear of the positions.
    func testDialLabelsStayClearAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openReview(in: app)
        element("review.add", in: app).tap()
        let hvac = element("review.add.hvac", in: app)
        XCTAssertTrue(hvac.waitUntilExists(timeout: 5))
        hvac.tap()
        let supply = app.buttons["Air comes out"]
        XCTAssertTrue(supply.waitUntilExists(timeout: 5))
        supply.tap()
        element("review.debug.lookUpFromInside", in: app).tap()
        let probe = element("review.probe.ceiling", in: app)
        XCTAssertTrue(probe.waitUntilExists(timeout: 5))
        // At the largest text size the placement banner grows tall and covers the probe. The
        // ceiling seen from inside fills the scene, so a tap left of the banner places the vent too.
        let banner = element("review.place.banner", in: app)
        let scene = element("review.scene", in: app)
        if banner.exists, banner.frame.intersects(probe.frame) {
            let x = (banner.frame.minX - scene.frame.minX) / 2 / scene.frame.width
            scene.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        } else {
            probe.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        let confirm = element("review.place.confirm", in: app)
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        confirm.tap()
        XCTAssertTrue(element("review.place.hvac.save", in: app).waitUntilExists(timeout: 5))
        reveal("review.place.hvac.direction.row", in: app).tap()
        reveal("review.place.hvac.direction.toTwoSides", in: app).tap()
        _ = reveal("review.place.hvac.dial.Top", in: app)
        _ = reveal("review.place.hvac.dial.Bottom", in: app)
        assertDialLabelsClearOfPositions(prefix: "review.place.hvac", in: app)
        capture("t29c-01-dial-largest-text")
    }
}
