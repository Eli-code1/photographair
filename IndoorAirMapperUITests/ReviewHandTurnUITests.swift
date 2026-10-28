import XCTest

/// Task 55 (review B, C1): a pinch with a selected sampler zooms and saves no turn. Only a clear
/// turn of two fingers turns a saved sampler. The demo's AE-104 stands on the table top.
@MainActor
final class ReviewHandTurnUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openDemoReviewWithAE104Selected() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-seedDemoProject", "-reviewPlacementProbes"]
        app.launch()
        let card = element("projects.card.Demo Classroom", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let room = element("project.viewRoom.Classroom 101", in: app)
        XCTAssertTrue(room.waitForExistence(timeout: 10))
        room.tap()
        let review = element("room.reviewButton", in: app)
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        let marker = element("review.marker.AE-104", in: app)
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        marker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(element("review.inspector.move", in: app).waitForExistence(timeout: 5), "AE-104 is selected")
        return app
    }

    private func transforms(in app: XCUIApplication) -> String {
        let probe = element("review.debug.samplerTransforms", in: app)
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        return (probe.value as? String) ?? ""
    }

    private func distance(in app: XCUIApplication) -> Double {
        let text = (element("review.scene", in: app).value as? String) ?? ""
        for pair in text.split(separator: " ") where pair.hasPrefix("dist=") {
            if let value = Double(pair.dropFirst("dist=".count)) { return value }
        }
        XCTFail("No distance in \(text)")
        return .nan
    }

    func testAPinchWithASlightTurnZoomsAndSavesNoTurn() throws {
        let app = openDemoReviewWithAE104Selected()
        let before = transforms(in: app)
        let distanceBefore = distance(in: app)
        let frame = element("review.scene", in: app).frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        // Fingers 140 points apart move to 300 apart, turned 6 degrees on the way: a zoom in.
        let angle = 6 * CGFloat.pi / 180
        let fingers: [(from: CGPoint, to: CGPoint)] = [CGFloat(1), -1].map { (side: CGFloat) -> (from: CGPoint, to: CGPoint) in
            let reachX: CGFloat = side * 150 * cos(angle)
            let reachY: CGFloat = side * 150 * sin(angle)
            return (from: CGPoint(x: center.x + side * 70, y: center.y), to: CGPoint(x: center.x + reachX, y: center.y + reachY))
        }
        try MultiTouchSynthesizer.move(fingers)
        sleep(2)
        XCTAssertEqual(transforms(in: app), before, "the stored facing is unchanged")
        XCTAssertLessThan(distance(in: app), distanceBefore * 0.9, "the pinch zoomed in")
    }

    func testAClearTurnOfTwoFingersTurnsTheSelectedSampler() {
        let app = openDemoReviewWithAE104Selected()
        let before = transforms(in: app)
        element("review.scene", in: app).rotate(.pi / 4, withVelocity: 1)
        sleep(2)
        XCTAssertNotEqual(transforms(in: app), before, "a clear turn is saved")
    }
}
