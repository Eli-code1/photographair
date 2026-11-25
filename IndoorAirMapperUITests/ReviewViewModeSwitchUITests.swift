import XCTest

/// "3D" after "Top" switches back. A tap in the middle of the inactive part, between its symbol
/// and its word, used to go nowhere.
@MainActor
final class ReviewViewModeSwitchUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The elevation from the scene's camera description ("az=.. el=.. ...").
    private func elevation(in app: XCUIApplication) -> Double {
        let value = (element("review.scene", in: app).value as? String) ?? ""
        guard let range = value.range(of: #"el=(-?\d+\.\d+)"#, options: .regularExpression) else { return .nan }
        return Double(value[range].dropFirst(3)) ?? .nan
    }

    func testThreeDAfterTopSwitchesBack() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingTemporaryDiskStore", "-seedDemoProject"]
        app.launch()
        element("projects.card.Demo Classroom", in: app).tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitUntilExists(timeout: 10))
        room.tap()
        element("room.reviewButton", in: app).tap()
        XCTAssertTrue(element("review.marker.AE-104", in: app).waitUntilExists(timeout: 10))

        for _ in 0..<3 {
            // Audit TEST-11: waits for the camera to get there, not a fixed second.
            element("review.view.top", in: app).tap()
            XCTAssertTrue(QuickWait.until(timeout: 5) { elevation(in: app) > 89 }, "Top looks straight down: \(elevation(in: app))")
            element("review.view.3d", in: app).tap()
            XCTAssertTrue(QuickWait.until(timeout: 5) { elevation(in: app) < 80 }, "3D is a view from the side again: \(elevation(in: app))")
            XCTAssertTrue(element("review.view.3d", in: app).isSelected)
        }
    }
}
