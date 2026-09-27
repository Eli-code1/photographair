import XCTest
import simd
@testable import IndoorAirMapperCore

/// Regression coverage for a chirality bug: `transformMatrix` and `pan` briefly computed a right
/// vector as `cross(worldUp, forward)` instead of `cross(forward, worldUp)`, which rolls the camera
/// 180 degrees about its own view axis (everything upside down and mirrored left/right, and "pan up"
/// moving the wrong way). None of `OrbitCameraTests` caught it because those tests never looked at the
/// X or Y column's actual direction, only that a NaN was absent and that some vector was orthogonal.
final class OrbitCameraHandednessTests: XCTestCase {
    /// A fixed-seed linear congruential generator, so "50 random poses" means the same 50 poses on
    /// every run.
    private struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func column(_ v: SIMD4<Float>) -> SIMD3<Float> {
        SIMD3<Float>(v.x, v.y, v.z)
    }

    func testLevelPoseProducesWorldAlignedRightHandedBasis() {
        let camera = OrbitCamera(target: SIMD3(0, 0, 0), distance: 5, azimuthRadians: 0, elevationRadians: 0)
        let matrix = camera.transformMatrix

        let xAxis = column(matrix.columns.0)
        let yAxis = column(matrix.columns.1)
        let zAxis = column(matrix.columns.2)
        let translation = column(matrix.columns.3)

        XCTAssertEqual(xAxis.x, 1, accuracy: 1e-5)
        XCTAssertEqual(xAxis.y, 0, accuracy: 1e-5)
        XCTAssertEqual(xAxis.z, 0, accuracy: 1e-5)

        XCTAssertEqual(yAxis.x, 0, accuracy: 1e-5)
        XCTAssertEqual(yAxis.y, 1, accuracy: 1e-5)
        XCTAssertEqual(yAxis.z, 0, accuracy: 1e-5)

        // Column 2 is camera backward: it points from the target toward the camera, i.e. the camera
        // sits on world +Z from the target at this pose, so backward is +Z.
        XCTAssertEqual(zAxis.x, 0, accuracy: 1e-5)
        XCTAssertEqual(zAxis.y, 0, accuracy: 1e-5)
        XCTAssertEqual(zAxis.z, 1, accuracy: 1e-5)

        XCTAssertEqual(translation.x, camera.position.x, accuracy: 1e-5)
        XCTAssertEqual(translation.y, camera.position.y, accuracy: 1e-5)
        XCTAssertEqual(translation.z, camera.position.z, accuracy: 1e-5)
    }

    func testFiftySeededRandomPosesProduceValidRightHandedOrthonormalBases() {
        var rng = SeededGenerator(seed: 42)
        let minElevationRadians: Float = -5 * .pi / 180
        let maxElevationRadians: Float = 89.9 * .pi / 180

        for iteration in 0..<50 {
            let azimuth = Float.random(in: -4 * .pi...(4 * .pi), using: &rng)
            let elevation = Float.random(in: minElevationRadians...maxElevationRadians, using: &rng)
            let distance = Float.random(in: 0.3...60, using: &rng)
            let target = SIMD3<Float>(
                Float.random(in: -20...20, using: &rng),
                Float.random(in: -20...20, using: &rng),
                Float.random(in: -20...20, using: &rng)
            )
            let camera = OrbitCamera(target: target, distance: distance, azimuthRadians: azimuth, elevationRadians: elevation)
            let matrix = camera.transformMatrix
            let xAxis = column(matrix.columns.0)
            let yAxis = column(matrix.columns.1)
            let zAxis = column(matrix.columns.2)

            let message = "iteration \(iteration): azimuth \(azimuth), elevation \(elevation)"

            XCTAssertGreaterThan(yAxis.y, 0, "up column should tilt toward world up: \(message)")

            XCTAssertEqual(simd_length(xAxis), 1, accuracy: 1e-4, message)
            XCTAssertEqual(simd_length(yAxis), 1, accuracy: 1e-4, message)
            XCTAssertEqual(simd_length(zAxis), 1, accuracy: 1e-4, message)
            XCTAssertEqual(simd_dot(xAxis, yAxis), 0, accuracy: 1e-4, message)
            XCTAssertEqual(simd_dot(yAxis, zAxis), 0, accuracy: 1e-4, message)
            XCTAssertEqual(simd_dot(xAxis, zAxis), 0, accuracy: 1e-4, message)

            // det([x y z]) = x . (y x z) for a matrix built from columns x, y, z.
            let determinant = simd_dot(xAxis, simd_cross(yAxis, zAxis))
            XCTAssertEqual(determinant, 1, accuracy: 1e-4, "basis should be right-handed: \(message)")

            let expectedForward = simd_normalize(target - camera.position)
            let actualForward = -zAxis
            XCTAssertEqual(simd_dot(actualForward, expectedForward), 1, accuracy: 1e-4, "forward should point from camera to target: \(message)")
        }
    }

    func testPanRightMovesTargetAlongWorldXOnLevelPose() {
        var camera = OrbitCamera(target: SIMD3(0, 0, 0), distance: 5, azimuthRadians: 0, elevationRadians: 0)
        camera.pan(deltaRight: 1, deltaUp: 0)
        XCTAssertEqual(camera.target.x, 1, accuracy: 1e-5)
        XCTAssertEqual(camera.target.y, 0, accuracy: 1e-5)
        XCTAssertEqual(camera.target.z, 0, accuracy: 1e-5)
    }

    func testPanUpMovesTargetAlongWorldYOnLevelPose() {
        var camera = OrbitCamera(target: SIMD3(0, 0, 0), distance: 5, azimuthRadians: 0, elevationRadians: 0)
        camera.pan(deltaRight: 0, deltaUp: 1)
        XCTAssertEqual(camera.target.x, 0, accuracy: 1e-5)
        XCTAssertEqual(camera.target.y, 1, accuracy: 1e-5)
        XCTAssertEqual(camera.target.z, 0, accuracy: 1e-5)
    }

    func testPointAboveTargetAndToTheRightHavePositiveCameraSpaceCoordinates() {
        let camera = OrbitCamera(target: SIMD3(0, 0, 0), distance: 5, azimuthRadians: 0, elevationRadians: 0)
        let matrix = camera.transformMatrix
        let inverse = simd_inverse(matrix)

        let above = camera.target + SIMD3<Float>(0, 1, 0)
        let aboveInCameraSpace = inverse * SIMD4<Float>(above, 1)
        XCTAssertGreaterThan(aboveInCameraSpace.y, 0)

        let rightAxis = column(matrix.columns.0)
        let toTheRight = camera.position + rightAxis
        let rightInCameraSpace = inverse * SIMD4<Float>(toTheRight, 1)
        XCTAssertGreaterThan(rightInCameraSpace.x, 0)
    }
}
