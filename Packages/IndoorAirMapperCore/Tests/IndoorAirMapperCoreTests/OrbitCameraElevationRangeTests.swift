import XCTest
import simd
@testable import IndoorAirMapperCore

/// The candidate room view needs to look up at a ceiling vent from inside the room, which the
/// 3D review's default range (-5 to 89.9 degrees) does not allow. The range is widened per camera.
final class OrbitCameraElevationRangeTests: XCTestCase {
    private let degree: Float = .pi / 180

    func testDefaultRangeIsUnchanged() {
        var camera = OrbitCamera(target: .zero, distance: 3, azimuthRadians: 0, elevationRadians: 0)
        XCTAssertEqual(camera.elevationRangeRadians, OrbitCamera.defaultElevationRangeRadians)
        XCTAssertEqual(OrbitCamera.defaultElevationRangeRadians.lowerBound, -5 * degree, accuracy: 1e-6)
        XCTAssertEqual(OrbitCamera.defaultElevationRangeRadians.upperBound, 89.9 * degree, accuracy: 1e-6)
        camera.orbit(deltaAzimuth: 0, deltaElevation: -1)
        XCTAssertEqual(camera.elevationRadians, -5 * degree, accuracy: 1e-6)
    }

    func testWidenedRangeAllowsLookingUp() {
        var camera = OrbitCamera(target: .zero, distance: 3, azimuthRadians: 0, elevationRadians: 0, elevationRangeRadians: OrbitCamera.fullElevationRangeRadians)
        camera.orbit(deltaAzimuth: 0, deltaElevation: -42 * degree)
        XCTAssertEqual(camera.elevationRadians, -42 * degree, accuracy: 1e-6)
        XCTAssertLessThan(camera.position.y, 0, "below the target, looking up")
        let matrix = camera.transformMatrix
        XCTAssertTrue((0..<4).allSatisfy { column in (0..<4).allSatisfy { matrix[column][$0].isFinite } })
    }

    func testWidenedRangeStillClampsShortOfStraightUpAndDown() {
        var camera = OrbitCamera(target: .zero, distance: 3, azimuthRadians: 0, elevationRadians: 0, elevationRangeRadians: OrbitCamera.fullElevationRangeRadians)
        camera.orbit(deltaAzimuth: 0, deltaElevation: -3)
        XCTAssertEqual(camera.elevationRadians, -89.9 * degree, accuracy: 1e-6)
        camera.orbit(deltaAzimuth: 0, deltaElevation: 6)
        XCTAssertEqual(camera.elevationRadians, 89.9 * degree, accuracy: 1e-6)
    }

    /// An initial elevation outside the range is kept as given (it is the caller's pose), but the
    /// first orbit brings it back into the range.
    func testOrbitClampsAnOutOfRangeStartIntoTheRange() {
        var camera = OrbitCamera(target: .zero, distance: 3, azimuthRadians: 0, elevationRadians: -0.8)
        camera.orbit(deltaAzimuth: 0.1, deltaElevation: 0)
        XCTAssertEqual(camera.elevationRadians, -5 * degree, accuracy: 1e-6)
    }
}
