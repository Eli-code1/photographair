import XCTest

/// The 3D review of the demo room (spec §53 to §59, §67). RealityKit content is not in the
/// accessibility tree, so screenshots are kept for checking the rendering by eye.
@MainActor
final class ReviewUITests: XCTestCase {
    /// Digits followed by a speed, flow, or air-change unit (spec §67).
    private static let airflowQuantityPattern = #"\d+([.,]\d+)?\s*(m/s|CFM|ACH)"#

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(element("review.resetButton", in: app).waitForExistence(timeout: 10))
        return app
    }

    private func segment(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.segmentedControls.buttons[name]
    }

    private func enableAirflow(in app: XCUIApplication) {
        segment("Airflow", in: app).tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        // A tap on the middle of a list row does not flip a switch, so tap the switch itself at the trailing edge.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    /// Saved as PNG files when TEST_RUNNER_REVIEW_SCREENSHOT_DIR is set, and always attached to the result bundle.
    private func capture(_ name: String, of app: XCUIApplication) {
        let screenshot = app.screenshot()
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

    func testReviewOpensForDemoRoom() {
        let app = openDemoReview()
        XCTAssertTrue(element("review.topViewButton", in: app).exists)
        XCTAssertTrue(element("review.perspectiveButton", in: app).exists)
        XCTAssertTrue(element("review.showMenu", in: app).exists)
        XCTAssertTrue(segment("Room", in: app).exists)
        XCTAssertTrue(segment("Samplers", in: app).exists)
        XCTAssertTrue(segment("HVAC", in: app).exists)
        XCTAssertTrue(segment("Airflow", in: app).exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Classroom 101", "Classroom 101")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(element("review.noScanNote", in: app).exists, "The demo room has geometry.")
        sleep(2)
        capture("review-perspective", of: app)
    }

    func testAirflowDisclaimerAppearsFirstAndContinueDismissesIt() {
        let app = openDemoReview()
        enableAirflow(in: app)
        let disclaimer = app.alerts["ESTIMATED AIR MOVEMENT"]
        XCTAssertTrue(disclaimer.waitForExistence(timeout: 5))
        let message = disclaimer.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "This visualization is a qualitative estimate based on room geometry and annotated HVAC locations.", "It is not a measurement of airflow speed or ventilation rate."))
        XCTAssertTrue(message.firstMatch.exists)
        XCTAssertFalse(element("review.airflowLegend", in: app).exists, "Nothing is drawn before the disclaimer is accepted.")
        capture("review-airflow-disclaimer", of: app)
        disclaimer.buttons["Continue"].firstMatch.tap()
        XCTAssertFalse(disclaimer.waitForExistence(timeout: 2))
        XCTAssertTrue(element("review.airflowLegend", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Estimated Air Movement"].exists)
        sleep(2)
        capture("review-airflow", of: app)
        element("review.scene", in: app).pinch(withScale: 2.2, velocity: 2)
        sleep(2)
        capture("review-airflow-zoomed", of: app)
    }

    func testNoAirflowNumbersAnywhereOnTheReviewScreen() {
        let app = openDemoReview()
        assertNoAirflowQuantities(in: app)
        enableAirflow(in: app)
        let disclaimer = app.alerts["ESTIMATED AIR MOVEMENT"]
        XCTAssertTrue(disclaimer.waitForExistence(timeout: 5))
        disclaimer.buttons["Continue"].firstMatch.tap()
        XCTAssertTrue(element("review.airflowLegend", in: app).waitForExistence(timeout: 15))
        assertNoAirflowQuantities(in: app)
        for name in ["Room", "Samplers", "HVAC"] {
            segment(name, in: app).tap()
            assertNoAirflowQuantities(in: app)
        }
    }

    func testTopViewAndSamplerInspector() {
        let app = openDemoReview()
        element("review.topViewButton", in: app).tap()
        sleep(2)
        capture("review-top", of: app)
        segment("Samplers", in: app).tap()
        let row = element("review.samplerRow.AE-104", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(element("review.inspector", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Nearest supply"].exists)
        XCTAssertTrue(app.staticTexts["Nearest return"].exists)
        capture("review-sampler-inspector", of: app)
    }
}
