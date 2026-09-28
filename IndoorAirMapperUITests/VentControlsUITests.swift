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
        if !review.waitForExistence(timeout: 2) {
            let card = element("projects.card.Demo Classroom", in: app)
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            card.tap()
            let room = element("project.viewRoom.Classroom 101", in: app)
            XCTAssertTrue(room.waitForExistence(timeout: 10))
            room.tap()
        }
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.marker.Supply 1", in: app).waitForExistence(timeout: 10))
    }

    /// Opens the edit sheet of the first supply, through the marker in the scene and the inspector.
    private func editSupply(in app: XCUIApplication) {
        let marker = element("review.marker.Supply 1", in: app)
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        marker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("review.inspector", in: app).waitForExistence(timeout: 5))
        element("review.inspector.edit", in: app).tap()
        XCTAssertTrue(element("review.edit.save", in: app).waitForExistence(timeout: 5))
    }

    /// Scrolls the edit form until the element can be tapped.
    private func reveal(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(identifier, in: app)
        for _ in 0..<8 where !(target.exists && target.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(identifier) cannot be reached", file: file, line: line)
        return target
    }

    private func label(_ identifier: String, in app: XCUIApplication) -> String {
        element(identifier, in: app).label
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

        // The demo vent has no size yet: switch it on, then slide and step the width.
        let notKnown = reveal("review.edit.sizeNotKnown", in: app)
        XCTAssertEqual(notKnown.value as? String, "1")
        // A tap on the middle of a list row does not flip a switch, so tap the switch at the trailing edge.
        notKnown.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(notKnown.value as? String, "0")
        let slider = reveal("review.edit.width.slider", in: app)
        slider.adjust(toNormalizedSliderPosition: 0.3)
        let slid = label("review.edit.width.value", in: app)
        XCTAssertTrue(slid.hasSuffix(" cm"), slid)
        let slidCentimeters = Int(slid.dropLast(3)) ?? -1
        XCTAssertNotEqual(slidCentimeters, 30, "The slider moved the width off its starting value.")
        reveal("review.edit.width.plus", in: app).tap()
        let widthText = "\(slidCentimeters + 1) cm"
        XCTAssertEqual(label("review.edit.width.value", in: app), widthText)
        XCTAssertEqual(slider.value as? String, "\(slidCentimeters + 1) centimeters")
        capture("t29-03-size-sliders")

        element("review.edit.save", in: app).tap()
        XCTAssertFalse(element("review.edit.save", in: app).waitForExistence(timeout: 3), "The sheet closes after saving.")

        // Leave the review and come back, so everything is read back from the store.
        app.navigationBars.buttons["Close"].tap()
        openReview(in: app)
        editSupply(in: app)
        XCTAssertEqual(label("review.edit.direction.current", in: app), "To one side")
        XCTAssertTrue(reveal("review.edit.dial.Right", in: app).isSelected)
        XCTAssertEqual(reveal("review.edit.width.value", in: app).label, widthText)
        XCTAssertEqual(label("review.edit.height.value", in: app), "30 cm")
        capture("t29-04-reopened")
    }
}
