import XCTest
import simd
@testable import IndoorAirMapperCore

final class ReviewCameraFramingTests: XCTestCase {
    private let fov: Float = 50 * .pi / 180
    private let roomMin = SIMD3<Float>(-4, 0, -3)
    private let roomMax = SIMD3<Float>(4, 3, 3)

    /// Projects with its own math (inverse of the camera-to-world transform, pinhole model), so the
    /// test does not trust the code it checks. Returns normalized coordinates, -1...1 at the edges.
    private func ndc(_ point: SIMD3<Float>, camera: OrbitCamera, aspect: Float) -> SIMD2<Float>? {
        let view = camera.transformMatrix.inverse
        let local = view * SIMD4<Float>(point, 1)
        let depth = -local.z
        guard depth > 0.01 else { return nil }
        let tanHalf = tan(fov / 2)
        return SIMD2<Float>(local.x / depth / (tanHalf * aspect), local.y / depth / tanHalf)
    }

    private func corners(_ minB: SIMD3<Float>, _ maxB: SIMD3<Float>) -> [SIMD3<Float>] {
        var result: [SIMD3<Float>] = []
        for x in [minB.x, maxB.x] { for y in [minB.y, maxB.y] { for z in [minB.z, maxB.z] { result.append(SIMD3(x, y, z)) } } }
        return result
    }

    private func assertFramed(aspect: Float, topView: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let camera = ReviewCameraFraming.camera(boundsMin: roomMin, boundsMax: roomMax, viewportAspect: aspect, verticalFOVRadians: fov, topView: topView)
        var extent: Float = 0
        for corner in corners(roomMin, roomMax) {
            guard let point = ndc(corner, camera: camera, aspect: aspect) else {
                return XCTFail("corner \(corner) is behind the camera", file: file, line: line)
            }
            XCTAssertLessThanOrEqual(abs(point.x), 1, "corner \(corner) clipped left or right", file: file, line: line)
            XCTAssertLessThanOrEqual(abs(point.y), 1, "corner \(corner) clipped top or bottom", file: file, line: line)
            extent = max(extent, abs(point.x), abs(point.y))
        }
        XCTAssertGreaterThan(extent, 0.7, "the room is too small in the view", file: file, line: line)
    }

    func testWideViewportFramesTheRoom() {
        assertFramed(aspect: 1.6, topView: false)
        assertFramed(aspect: 1.6, topView: true)
    }

    func testTallViewportFramesTheRoom() {
        assertFramed(aspect: 0.55, topView: false)
        assertFramed(aspect: 0.55, topView: true)
    }

    func testKeepsOrbitCameraAnglesAndTarget() {
        let camera = ReviewCameraFraming.camera(boundsMin: roomMin, boundsMax: roomMax, viewportAspect: 1, verticalFOVRadians: fov, topView: false)
        let reference = OrbitCamera.framing(boundsMin: roomMin, boundsMax: roomMax)
        XCTAssertEqual(camera.azimuthRadians, reference.azimuthRadians)
        XCTAssertEqual(camera.elevationRadians, reference.elevationRadians)
        XCTAssertEqual(camera.target, reference.target)
        let top = ReviewCameraFraming.camera(boundsMin: roomMin, boundsMax: roomMax, viewportAspect: 1, verticalFOVRadians: fov, topView: true)
        XCTAssertEqual(top.elevationRadians, OrbitCamera.topView(boundsMin: roomMin, boundsMax: roomMax).elevationRadians)
    }

    func testSinglePointGivesASaneDistance() {
        let point = SIMD3<Float>(1, 1, 1)
        let camera = ReviewCameraFraming.camera(boundsMin: point, boundsMax: point, viewportAspect: 1.3, verticalFOVRadians: fov, topView: false)
        XCTAssertGreaterThanOrEqual(camera.distance, 1)
        XCTAssertLessThanOrEqual(camera.distance, 20)
        XCTAssertEqual(camera.target, point)
    }

    func testInvalidInputGivesTheDefaultCamera() {
        let inverted = ReviewCameraFraming.camera(boundsMin: roomMax, boundsMax: roomMin, viewportAspect: 1, verticalFOVRadians: fov, topView: false)
        XCTAssertEqual(inverted, ReviewCameraFraming.defaultCamera)
        let nan = ReviewCameraFraming.camera(boundsMin: SIMD3<Float>(Float.nan, 0, 0), boundsMax: roomMax, viewportAspect: 1, verticalFOVRadians: fov, topView: false)
        XCTAssertEqual(nan, ReviewCameraFraming.defaultCamera)
        let flat = ReviewCameraFraming.camera(boundsMin: roomMin, boundsMax: roomMax, viewportAspect: 0, verticalFOVRadians: fov, topView: false)
        XCTAssertTrue(flat.distance.isFinite)
        XCTAssertGreaterThan(flat.distance, 1)
    }

    func testProjectionMatchesIndependentMath() throws {
        let camera = ReviewCameraFraming.camera(boundsMin: roomMin, boundsMax: roomMax, viewportAspect: 0.8, verticalFOVRadians: fov, topView: false)
        for corner in corners(roomMin, roomMax) {
            let expected = try XCTUnwrap(ndc(corner, camera: camera, aspect: 0.8))
            let actual = try XCTUnwrap(ReviewCameraFraming.project(corner, camera: camera, viewportAspect: 0.8, verticalFOVRadians: fov))
            XCTAssertEqual(actual.x, expected.x, accuracy: 1e-4)
            XCTAssertEqual(actual.y, expected.y, accuracy: 1e-4)
        }
        XCTAssertEqual(try XCTUnwrap(ReviewCameraFraming.project(camera.target, camera: camera, viewportAspect: 0.8, verticalFOVRadians: fov)).x, 0, accuracy: 1e-4)
    }

    func testPointBehindTheCameraDoesNotProject() {
        let camera = OrbitCamera(target: .zero, distance: 5, azimuthRadians: 0, elevationRadians: 0)
        XCTAssertNil(ReviewCameraFraming.project(SIMD3(0, 0, 10), camera: camera, viewportAspect: 1, verticalFOVRadians: fov))
    }

    func testRayThroughAProjectedPointPassesThroughIt() throws {
        let camera = ReviewCameraFraming.camera(boundsMin: roomMin, boundsMax: roomMax, viewportAspect: 1.2, verticalFOVRadians: fov, topView: false)
        let point = SIMD3<Float>(1, 0.95, 0.5)
        let screen = try XCTUnwrap(ReviewCameraFraming.project(point, camera: camera, viewportAspect: 1.2, verticalFOVRadians: fov))
        let ray = ReviewCameraFraming.ray(throughNormalized: screen, camera: camera, viewportAspect: 1.2, verticalFOVRadians: fov)
        let toPoint = point - ray.origin
        let along = simd_dot(toPoint, ray.direction)
        XCTAssertEqual(simd_length(ray.direction), 1, accuracy: 1e-4)
        XCTAssertEqual(simd_distance(ray.origin + ray.direction * along, point), 0, accuracy: 1e-3)
    }
}
