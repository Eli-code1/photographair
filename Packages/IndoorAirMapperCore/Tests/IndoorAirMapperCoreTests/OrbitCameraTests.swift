import XCTest
import simd
@testable import IndoorAirMapperCore

final class OrbitCameraTests: XCTestCase {
    private let boundsMin = SIMD3<Float>(-4, 0, -3)
    private let boundsMax = SIMD3<Float>(4, 3, 3)

    private var boundsCorners: [SIMD3<Float>] {
        [
            SIMD3(boundsMin.x, boundsMin.y, boundsMin.z),
            SIMD3(boundsMax.x, boundsMin.y, boundsMin.z),
            SIMD3(boundsMin.x, boundsMax.y, boundsMin.z),
            SIMD3(boundsMax.x, boundsMax.y, boundsMin.z),
            SIMD3(boundsMin.x, boundsMin.y, boundsMax.z),
            SIMD3(boundsMax.x, boundsMin.y, boundsMax.z),
            SIMD3(boundsMin.x, boundsMax.y, boundsMax.z),
            SIMD3(boundsMax.x, boundsMax.y, boundsMax.z),
        ]
    }

    private func matrixHasNoNaN(_ matrix: simd_float4x4) -> Bool {
        for column in [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3] {
            if !column.x.isFinite || !column.y.isFinite || !column.z.isFinite || !column.w.isFinite {
                return false
            }
        }
        return true
    }

    func testFramingLooksAtCenterAndAllCornersInFront() {
        let camera = OrbitCamera.framing(boundsMin: boundsMin, boundsMax: boundsMax)
        let expectedCenter = (boundsMin + boundsMax) / 2

        XCTAssertEqual(camera.target.x, expectedCenter.x, accuracy: 1e-4)
        XCTAssertEqual(camera.target.y, expectedCenter.y, accuracy: 1e-4)
        XCTAssertEqual(camera.target.z, expectedCenter.z, accuracy: 1e-4)

        let forward = simd_normalize(camera.target - camera.position)
        for corner in boundsCorners {
            let toCorner = corner - camera.position
            XCTAssertGreaterThan(simd_dot(forward, toCorner), 0, "corner \(corner) should be in front of the camera")
        }
    }

    func testTopViewElevationAtClampMaximumAndPositionDirectlyAboveCenter() {
        let camera = OrbitCamera.topView(boundsMin: boundsMin, boundsMax: boundsMax)
        let expectedCenter = (boundsMin + boundsMax) / 2
        let maxElevationRadians: Float = 89.9 * .pi / 180

        XCTAssertEqual(camera.elevationRadians, maxElevationRadians, accuracy: 1e-6)
        // At 89.9 degrees (not exactly 90, so the look-at basis never degenerates) the camera sits
        // almost, but not quite exactly, above the center. A loose tolerance reflects that residual.
        XCTAssertEqual(camera.position.x, expectedCenter.x, accuracy: 0.1)
        XCTAssertEqual(camera.position.z, expectedCenter.z, accuracy: 0.1)
        XCTAssertGreaterThan(camera.position.y, expectedCenter.y)
    }

    func testOrbitBeyondLimitClamps() {
        var camera = OrbitCamera.framing(boundsMin: boundsMin, boundsMax: boundsMax)
        camera.orbit(deltaAzimuth: 0, deltaElevation: 1000)
        XCTAssertEqual(camera.elevationRadians, 89.9 * .pi / 180, accuracy: 1e-5)

        camera.orbit(deltaAzimuth: 0, deltaElevation: -1000)
        XCTAssertEqual(camera.elevationRadians, -5 * .pi / 180, accuracy: 1e-5)
    }

    func testZoomClampsAtMinimumAndMaximum() {
        var camera = OrbitCamera.framing(boundsMin: boundsMin, boundsMax: boundsMax)
        camera.zoom(scale: 0.00001)
        XCTAssertEqual(camera.distance, OrbitCamera.distanceRangeMeters.lowerBound, accuracy: 1e-5)

        camera.zoom(scale: 100000)
        XCTAssertEqual(camera.distance, OrbitCamera.distanceRangeMeters.upperBound, accuracy: 1e-5)
    }

    func testTransformMatrixHasNoNaNWhenLookingStraightDown() {
        let camera = OrbitCamera.topView(boundsMin: boundsMin, boundsMax: boundsMax)
        XCTAssertTrue(matrixHasNoNaN(camera.transformMatrix))
    }

    func testPanMovesTargetAndPositionByTheSameVector() {
        var camera = OrbitCamera.framing(boundsMin: boundsMin, boundsMax: boundsMax)
        let originalTarget = camera.target
        let originalPosition = camera.position

        camera.pan(deltaRight: 1.5, deltaUp: 0.5)

        let targetDelta = camera.target - originalTarget
        let positionDelta = camera.position - originalPosition
        XCTAssertEqual(targetDelta.x, positionDelta.x, accuracy: 1e-4)
        XCTAssertEqual(targetDelta.y, positionDelta.y, accuracy: 1e-4)
        XCTAssertEqual(targetDelta.z, positionDelta.z, accuracy: 1e-4)
        XCTAssertGreaterThan(simd_length(targetDelta), 0)
    }
}
