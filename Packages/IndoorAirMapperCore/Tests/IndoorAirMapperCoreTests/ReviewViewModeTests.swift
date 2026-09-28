import XCTest
import simd
@testable import IndoorAirMapperCore

/// The review's two-part view control ("3D" and "Top"): which mode is active after each action.
final class ReviewViewModeTests: XCTestCase {
    private typealias Rule = ReviewViewModeRule

    func testChoosingTheActiveModeDoesNothing() {
        XCTAssertEqual(Rule.change(from: .threeD, action: .choose(.threeD)), ReviewViewModeChange(mode: .threeD, movesCamera: false))
        XCTAssertEqual(Rule.change(from: .top, action: .choose(.top)), ReviewViewModeChange(mode: .top, movesCamera: false))
    }

    func testChoosingTheOtherModeSwitchesAndMovesTheCamera() {
        XCTAssertEqual(Rule.change(from: .threeD, action: .choose(.top)), ReviewViewModeChange(mode: .top, movesCamera: true))
        XCTAssertEqual(Rule.change(from: .top, action: .choose(.threeD)), ReviewViewModeChange(mode: .threeD, movesCamera: true))
    }

    func testResetReframesTheActiveMode() {
        XCTAssertEqual(Rule.change(from: .threeD, action: .reset), ReviewViewModeChange(mode: .threeD, movesCamera: true))
        XCTAssertEqual(Rule.change(from: .top, action: .reset), ReviewViewModeChange(mode: .top, movesCamera: true))
    }

    /// Top is a fixed straight-down view, so turning the view leaves it.
    func testOrbitingInTopSwitchesTo3D() {
        XCTAssertEqual(Rule.change(from: .top, action: .orbit), ReviewViewModeChange(mode: .threeD, movesCamera: false))
        XCTAssertEqual(Rule.change(from: .threeD, action: .orbit), ReviewViewModeChange(mode: .threeD, movesCamera: false))
    }

    /// Panning and zooming keep looking straight down.
    func testPanAndZoomKeepTheMode() {
        for action in [ReviewCameraAction.pan, .zoom] {
            XCTAssertEqual(Rule.change(from: .top, action: action).mode, .top)
            XCTAssertEqual(Rule.change(from: .threeD, action: action).mode, .threeD)
            XCTAssertFalse(Rule.change(from: .top, action: action).movesCamera)
        }
    }

    func testAccessibilityLabels() {
        XCTAssertEqual(ReviewViewMode.threeD.title, "3D")
        XCTAssertEqual(ReviewViewMode.top.title, "Top")
        XCTAssertEqual(ReviewViewMode.threeD.accessibilityLabel, "3D view")
        XCTAssertEqual(ReviewViewMode.top.accessibilityLabel, "Top view")
    }

    // MARK: Animation

    func testInterpolationRunsFromStartToEnd() {
        let start = OrbitCamera(target: SIMD3<Float>(0, 1, 0), distance: 10, azimuthRadians: .pi / 4, elevationRadians: .pi / 6)
        let end = OrbitCamera(target: SIMD3<Float>(2, 1, 0), distance: 6, azimuthRadians: 0, elevationRadians: 89.9 * .pi / 180)
        XCTAssertEqual(start.interpolated(to: end, fraction: 0), start)
        XCTAssertEqual(start.interpolated(to: end, fraction: 1), end)
        let middle = start.interpolated(to: end, fraction: 0.5)
        XCTAssertEqual(middle.distance, 8, accuracy: 1e-5)
        XCTAssertEqual(middle.target.x, 1, accuracy: 1e-5)
        XCTAssertEqual(middle.azimuthRadians, .pi / 8, accuracy: 1e-5)
        XCTAssertEqual(start.interpolated(to: end, fraction: 2), end, "Clamped")
    }

    func testInterpolationTurnsTheShortWayAround() {
        let start = OrbitCamera(target: .zero, distance: 5, azimuthRadians: 0.1, elevationRadians: 0.5)
        let end = OrbitCamera(target: .zero, distance: 5, azimuthRadians: 2 * .pi - 0.1, elevationRadians: 0.5)
        XCTAssertEqual(start.interpolated(to: end, fraction: 0.5).azimuthRadians, 0, accuracy: 1e-5)
        XCTAssertEqual(start.interpolated(to: end, fraction: 1), end, "Ends exactly on the requested camera")
    }
}
