import XCTest

/// The raw pictures for the App Store product page (2026-11-16), taken on the demo project with made-up
/// readings, so no one's real rooms show. It runs only when STORE_SCREENSHOT_DIR is set (TEST_RUNNER_ in
/// front of it on the command line); the full suite skips it. The store is a temporary one with no key, so nothing is sent.
@MainActor
final class StoreScreenshotsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    private var directory: String? { ProcessInfo.processInfo.environment["STORE_SCREENSHOT_DIR"] }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func settle(_ seconds: Double = 1.5) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "the screen settles")], timeout: seconds)
    }

    private func save(_ name: String) {
        guard let directory else { return }
        let screenshot = XCUIScreen.main.screenshot()
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        // Also kept in the test's results, so a run on the Mac Studio brings the pictures back (2026-11-30).
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func scrollTo(_ target: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            guard !(target.exists && target.isHittable) else { break }
            app.swipeUp()
        }
    }

    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        guard directory != nil else {
            throw XCTSkip("The store pictures are taken only when STORE_SCREENSHOT_DIR is set.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"] + extra
        app.launch()
        XCTAssertTrue(element("projects.card.Demo Classroom", in: app).waitUntilExists(timeout: 20))
        return app
    }

    private func openRoom(_ room: String, in app: XCUIApplication) {
        element("projects.card.Demo Classroom", in: app).tap()
        let row = element("project.viewRoom.\(room)", in: app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        settle()
        save("project-\(room)")
        row.tap()
        XCTAssertTrue(element("room.reviewButton", in: app).waitUntilExists(timeout: 10))
    }

    func test1ProjectsAndRoom() throws {
        let app = try launch()
        settle()
        save("01-projects")
        openRoom("Classroom 101", in: app)
        settle()
        save("02-room")
    }

    /// The 3D room a little closer, so it fills its side of the screen.
    private func zoomIn(_ app: XCUIApplication) {
        let scene = element("review.scene", in: app)
        if scene.exists { scene.pinch(withScale: 1.2, velocity: 1.0) }
        settle(3)
    }

    func test2ReviewIn3D() throws {
        let app = try launch()
        openRoom("Classroom 101", in: app)
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 15))
        settle(3)
        save("05-review-3d")
        zoomIn(app)
        save("05b-review-3d-closer")
        element("review.segment.Vents", in: app).tap()
        settle(2)
        save("06-review-vents")
        element("review.segment.Samplers", in: app).tap()
        settle(2)
        save("07-review-samplers")
    }

    func test3Airflow() throws {
        let app = try launch(["-seedHVACCandidates", "-uiTestingCO2Seed", "exchange"])
        openRoom("Classroom 101", in: app)
        element("room.reviewButton", in: app).tap()
        let tab = element("review.segment.Airflow", in: app)
        XCTAssertTrue(tab.waitUntilExists(timeout: 15))
        settle(2)
        zoomIn(app)
        tab.tap()
        let toggle = app.switches["review.airflowToggle"]
        XCTAssertTrue(toggle.waitUntilExists(timeout: 5))
        toggle.flipSwitch()
        XCTAssertTrue(element("review.airflowLegend", in: app).waitUntilExists(timeout: 20))
        settle(5)
        save("09-airflow")
    }

    func test4FreshAir() throws {
        let app = try launch(["-seedHVACCandidates", "-uiTestingAranetStub", "-uiTestingCO2Seed", "exchange"])
        openRoom("HVAC Candidate Test Room", in: app)
        let row = element("room.co2", in: app)
        _ = row.waitUntilExists(timeout: 5)
        scrollTo(row, in: app)
        if row.exists && row.isHittable {
            row.tap()
            XCTAssertTrue(element("co2.pastSession.0", in: app).waitUntilExists(timeout: 10))
            settle()
            save("10-co2-list")
            element("co2.pastSession.0", in: app).tap()
        } else {
            // The other way in: Review in 3D, Airflow, View CO2 Reading.
            for _ in 0..<8 { app.swipeDown() }
            element("room.reviewButton", in: app).tap()
            let tab = element("review.segment.Airflow", in: app)
            XCTAssertTrue(tab.waitUntilExists(timeout: 15))
            tab.tap()
            let link = element("review.airflowCO2Link", in: app)
            XCTAssertTrue(link.waitUntilExists(timeout: 10))
            scrollTo(link, in: app)
            link.tap()
        }
        XCTAssertTrue(element("co2.air.result.0", in: app).waitUntilExists(timeout: 10))
        settle()
        save("11-co2-answer-top")
        app.swipeUp()
        settle()
        save("12-co2-answer-lower")
    }
}
