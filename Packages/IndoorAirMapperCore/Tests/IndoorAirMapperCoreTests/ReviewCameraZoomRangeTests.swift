import XCTest
import simd
@testable import IndoorAirMapperCore

/// The review framing picks a camera distance and the pinch gesture changes it. Both must agree on
/// how near and how far the camera may go, or the first pinch after opening a room would jump.
final class ReviewCameraZoomRangeTests: XCTestCase {
    private let range = OrbitCamera.distanceRangeMeters

    private func framedDistance(halfExtent: Float, topView: Bool) -> Float {
        ReviewCameraFraming.camera(
            boundsMin: SIMD3<Float>(repeating: -halfExtent),
            boundsMax: SIMD3<Float>(repeating: halfExtent),
            viewportAspect: 4.0 / 3.0,
            verticalFOVRadians: 50 * .pi / 180,
            topView: topView
        ).distance
    }

    func testZoomStopsAtTheEndsOfTheRange() {
        var camera = ReviewCameraFraming.defaultCamera
        camera.zoom(scale: 0.00001)
        XCTAssertEqual(camera.distance, range.lowerBound)
        camera.zoom(scale: 100000)
        XCTAssertEqual(camera.distance, range.upperBound)
    }

    func testFramingNeverLeavesTheRangeZoomAllows() {
        for halfExtent: Float in [0, 0.01, 1, 5, 40, 500] {
            for topView in [false, true] {
                let distance = framedDistance(halfExtent: halfExtent, topView: topView)
                XCTAssertTrue(range.contains(distance), "half extent \(halfExtent), top view \(topView): \(distance) m")
            }
        }
    }

    func testARoomTooLargeToFitIsFramedFromTheFarEndOfTheRange() {
        XCTAssertEqual(framedDistance(halfExtent: 500, topView: false), range.upperBound, accuracy: 1e-3)
    }

    func testZoomingByOneKeepsAFramedCameraWhereItIs() {
        for halfExtent: Float in [0.01, 5, 500] {
            var camera = ReviewCameraFraming.camera(
                boundsMin: SIMD3<Float>(repeating: -halfExtent),
                boundsMax: SIMD3<Float>(repeating: halfExtent),
                viewportAspect: 4.0 / 3.0,
                verticalFOVRadians: 50 * .pi / 180,
                topView: false
            )
            let framed = camera.distance
            camera.zoom(scale: 1)
            XCTAssertEqual(camera.distance, framed, "half extent \(halfExtent)")
        }
    }
}
