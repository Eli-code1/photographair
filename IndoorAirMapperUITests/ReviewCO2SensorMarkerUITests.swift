import XCTest

/// A placed CO2 sensor shows in Review in 3D, read-only, and counts as nothing else
/// (`-seedCO2SensorSpots`: made-up readings in the demo classroom, three spots). A room with no
/// placed sensor stays as it was. Screenshots go to MARKER_SCREENSHOT_DIR when it is set
/// (TEST_RUNNER_ in front of it on the xcodebuild side).
@MainActor
final class ReviewCO2SensorMarkerUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func save(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["MARKER_SCREENSHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }

    private func openReview(seeded: Bool, dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject"] + (seeded ? ["-seedCO2SensorSpots"] : []) + (dark ? ["-uiTestingDarkMode"] : [])
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitForExistence(timeout: 10))
        sleep(1)
        return app
    }

    private func markers(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "review.co2Sensor."))
    }

    private func showSwitch(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.switches[title].firstMatch.exists ? app.switches[title].firstMatch : app.buttons[title].firstMatch
    }

    func testPlacedSensorsShowOncePerSpotAndAreLabelled() {
        let app = openReview(seeded: true)
        // A running reading, one spot of two past readings, one more past reading. Not placed and
        // not finite show nothing, and the scene didn't crash on them.
        XCTAssertEqual(markers(in: app).count, 3)
        XCTAssertEqual(element("review.co2Sensor.0", in: app).label, "CO2 sensor")
        save("01-review-3d-light")
        element("review.view.top", in: app).tap()
        sleep(1)
        XCTAssertEqual(markers(in: app).count, 3)
        save("02-review-top-light")
    }

    func testPlacedSensorsInDarkMode() {
        let app = openReview(seeded: true, dark: true)
        XCTAssertEqual(markers(in: app).count, 3)
        save("03-review-3d-dark")
        element("review.showMenu", in: app).tap()
        XCTAssertTrue(showSwitch("CO2 sensors", in: app).waitForExistence(timeout: 5))
        save("04-show-menu-dark")
    }

    func testTheShowMenuNamesThemAndHidesThem() {
        let app = openReview(seeded: true)
        element("review.showMenu", in: app).tap()
        let toggle = showSwitch("CO2 sensors", in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        save("05-show-menu-light")
        toggle.tap()
        sleep(1)
        XCTAssertEqual(markers(in: app).count, 0)
        save("06-sensors-hidden")
    }

    /// Read-only, and nothing else counts them: the Samplers and Vents lists stay at the demo's
    /// own numbers, and a tap on a marker opens nothing.
    func testAMarkerOpensNothingAndCountsAsNothingElse() {
        let app = openReview(seeded: true)
        for index in 0..<3 {
            let marker = element("review.co2Sensor.\(index)", in: app)
            XCTAssertTrue(marker.exists)
            XCTAssertFalse(marker.elementType == .button)
        }
        // The spot by the far wall has no sampler or vent in line with it.
        element("review.co2Sensor.0", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        XCTAssertTrue(element("review.roomPanel", in: app).exists, "the Room panel stays, no inspector opened")

        app.buttons["Samplers"].firstMatch.tap()
        XCTAssertTrue(element("review.samplerRow.AE-104", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "review.samplerRow.")).count, 2)
        app.buttons["Vents"].firstMatch.tap()
        XCTAssertTrue(element("review.hvacRow", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "review.hvacRow").count, 3)
    }

    func testARoomWithNoPlacedSensorStaysAsItWas() {
        let app = openReview(seeded: false)
        XCTAssertEqual(markers(in: app).count, 0)
        save("07-no-sensor-room")
        element("review.showMenu", in: app).tap()
        XCTAssertTrue(showSwitch("Vents", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(showSwitch("CO2 sensors", in: app).exists)
        save("08-no-sensor-show-menu")
    }
}
