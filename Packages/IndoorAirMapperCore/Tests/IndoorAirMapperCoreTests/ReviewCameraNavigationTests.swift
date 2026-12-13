import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 151: fingers move the 3D review camera so the room stays under them, on a small iPhone as on an iPad.
final class ReviewCameraNavigationTests: XCTestCase {
    private let fov: Float = 50 * .pi / 180
    /// About an iPhone 13 mini's half-height view of the room, wider than tall.
    private let aspect: Float = 375 / 313
    private let camera = OrbitCamera(target: SIMD3<Float>(0, 1.5, 0), distance: 12, azimuthRadians: .pi / 4, elevationRadians: .pi / 6)

    private func transform(rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)), at position: SIMD3<Float>) throws -> SpatialTransform {
        var matrix = simd_float4x4(rotation)
        matrix.columns.3 = SIMD4<Float>(position, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// An 8 m by 6 m floor at y = 0.
    private func floorOnly() throws -> RoomGeometry {
        let floor = RoomSurface(kind: .floor, transform: try transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)), at: .zero), dimensions: CodableVector3(x: 8, y: 6, z: 0))
        return RoomGeometry(source: .fixture, surfaces: [floor], objects: [], capturedAt: Date(timeIntervalSince1970: 0))
    }

    private func project(_ point: SIMD3<Float>, _ camera: OrbitCamera, _ projection: ReviewProjection = .perspective) -> SIMD2<Float>? {
        ReviewCameraFraming.project(point, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: projection)
    }

    func testPinchOverAFloorCornerZoomsTowardThatCornerAndKeepsItUnderTheFingers() throws {
        let fingers = SIMD2<Float>(-0.3, -0.4)
        let focus = ReviewCameraNavigation.focusPoint(normalized: fingers, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .perspective, geometry: try floorOnly())
        XCTAssertEqual(focus.y, 0, accuracy: 1e-3, "the point under the fingers is on the floor")

        let closer = ReviewCameraNavigation.zoomed(camera, scale: 0.5, about: focus)
        XCTAssertEqual(closer.distance, 6, accuracy: 1e-4)
        let onScreen = try XCTUnwrap(project(focus, closer))
        XCTAssertEqual(onScreen.x, fingers.x, accuracy: 1e-3)
        XCTAssertEqual(onScreen.y, fingers.y, accuracy: 1e-3)
        XCTAssertLessThan(simd_distance(closer.target, focus), simd_distance(camera.target, focus), "the view moved toward the corner, not the room's middle")
    }

    func testPinchOverEmptySpaceStillZoomsTowardTheFingers() {
        let fingers = SIMD2<Float>(0.7, 0.8)
        let focus = ReviewCameraNavigation.focusPoint(normalized: fingers, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .perspective, geometry: nil)
        let closer = ReviewCameraNavigation.zoomed(camera, scale: 0.7, about: focus)
        let onScreen = project(focus, closer)
        XCTAssertEqual(onScreen?.x ?? .nan, fingers.x, accuracy: 1e-3)
        XCTAssertEqual(onScreen?.y ?? .nan, fingers.y, accuracy: 1e-3)
    }

    func testPinchInTheTopViewKeepsThePointUnderTheFingers() throws {
        let top = OrbitCamera(target: SIMD3<Float>(0, 1.5, 0), distance: 12, azimuthRadians: 0, elevationRadians: 89.9 * .pi / 180)
        let fingers = SIMD2<Float>(0.4, -0.3)
        let focus = ReviewCameraNavigation.focusPoint(normalized: fingers, camera: top, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic, geometry: try floorOnly())
        let closer = ReviewCameraNavigation.zoomed(top, scale: 0.5, about: focus)
        let onScreen = try XCTUnwrap(project(focus, closer, .orthographic))
        XCTAssertEqual(onScreen.x, fingers.x, accuracy: 1e-3)
        XCTAssertEqual(onScreen.y, fingers.y, accuracy: 1e-3)
    }

    func testAPinchStopsAtTheClosestDistanceWithoutSlidingTheView() {
        var near = camera
        near.distance = OrbitCamera.distanceRangeMeters.lowerBound
        let result = ReviewCameraNavigation.zoomed(near, scale: 0.5, about: SIMD3<Float>(3, 0, 2))
        XCTAssertEqual(result, near)
    }

    func testAnUnusablePinchChangesNothing() {
        XCTAssertEqual(ReviewCameraNavigation.zoomed(camera, scale: 0, about: .zero), camera)
        XCTAssertEqual(ReviewCameraNavigation.zoomed(camera, scale: .nan, about: .zero), camera)
        XCTAssertEqual(ReviewCameraNavigation.zoomed(camera, scale: 0.5, about: SIMD3<Float>(.infinity, 0, 0)), camera)
    }

    func testATwoFingerDragMovesTheRoomAsFarAsTheFingers() {
        let height: Float = 313
        let meters = ReviewCameraNavigation.metersPerPoint(camera: camera, viewportHeightPoints: height, verticalFOVRadians: fov)
        var moved = camera
        // Fingers 100 points to the right: the target moves left, so what was at the target is 100 points right.
        moved.pan(deltaRight: -100 * meters, deltaUp: 0)
        let before = project(camera.target, camera)
        let after = project(camera.target, moved)
        let pointsMoved = ((after?.x ?? 0) - (before?.x ?? 0)) / 2 * height * aspect
        XCTAssertEqual(pointsMoved, 100, accuracy: 0.5)
    }

    func testTheCenterStaysWithinAMeterOfTheRoom() {
        var far = camera
        far.target = SIMD3<Float>(40, -9, 2)
        let kept = ReviewCameraNavigation.keptNearRoom(far, boundsMin: SIMD3<Float>(-4, 0, -3), boundsMax: SIMD3<Float>(4, 3, 3))
        XCTAssertEqual(kept.target, SIMD3<Float>(5, -1, 2))
        XCTAssertEqual(kept.distance, far.distance)
        XCTAssertEqual(ReviewCameraNavigation.keptNearRoom(far, boundsMin: nil, boundsMax: nil), far)
    }

    func testAPinchNearASamplerZoomsTowardTheSamplerNotTheWallBehindIt() throws {
        let height: Float = 313
        let sampler = SIMD3<Float>(-2.5, 1.2, -2.4)
        let onScreen = try XCTUnwrap(project(sampler, camera))
        // Fingers 30 points to the right of the sampler, over the wall behind it.
        let fingers = onScreen + SIMD2<Float>(30 * 2 / (height * aspect), 0)
        let focus = ReviewCameraNavigation.focusPoint(normalized: fingers, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .perspective, geometry: try floorOnly(), markers: [SIMD3<Float>(2, 1, 2), sampler], viewportHeightPoints: height)
        XCTAssertEqual(focus, sampler)
        let farFingers = onScreen + SIMD2<Float>(120 * 2 / (height * aspect), 0)
        let notNear = ReviewCameraNavigation.focusPoint(normalized: farFingers, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .perspective, geometry: try floorOnly(), markers: [sampler], viewportHeightPoints: height)
        XCTAssertNotEqual(notNear, sampler, "a sampler far from the fingers is not picked")
    }

    func testOneBigPinchStopsAMeterFromTheSpot() {
        let focus = SIMD3<Float>(-3, 1.8, -3)
        let closer = ReviewCameraNavigation.zoomed(camera, scale: 0.01, about: focus)
        XCTAssertEqual(simd_distance(closer.position, focus), ReviewCameraNavigation.minimumFocusDistanceMeters, accuracy: 1e-3)
        let again = ReviewCameraNavigation.zoomed(closer, scale: 0.5, about: focus)
        XCTAssertEqual(again.distance, closer.distance, accuracy: 1e-4, "already a meter away: no closer")
        let out = ReviewCameraNavigation.zoomed(closer, scale: 2, about: focus)
        XCTAssertGreaterThan(out.distance, closer.distance, "zooming out still works")
    }
}
