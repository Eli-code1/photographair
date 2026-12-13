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
        // Fingers 100 points to the right: what was at the view's center is 100 points right.
        let moved = ReviewCameraNavigation.panned(camera, byPoints: SIMD2<Float>(100, 0), grabbing: camera.target, viewportHeightPoints: 313, verticalFOVRadians: fov, projection: .perspective)
        let before = project(camera.target, camera)
        let after = project(camera.target, moved)
        let pointsMoved = ((after?.x ?? 0) - (before?.x ?? 0)) / 2 * 313 * aspect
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

    // MARK: The spot under the fingers stays under them (task 151, "make sure the interaction still feels natural")

    private let height: Float = 313

    /// Normalized screen travel for a finger move in points (x right, y down, as UIKit gives it).
    private func normalized(_ points: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(points.x * 2 / (height * aspect), -points.y * 2 / height)
    }

    func testADragKeepsANearSamplerUnderTheFingersNotJustTheRoomsMiddle() throws {
        // A sampler much closer to the camera than the view's center: dragged at the center's depth it ran ahead of
        // the fingers.
        let sampler = SIMD3<Float>(4, 1.2, 4)
        let before = try XCTUnwrap(project(sampler, camera))
        let moved = ReviewCameraNavigation.panned(camera, byPoints: SIMD2<Float>(40, -25), grabbing: sampler, viewportHeightPoints: height, verticalFOVRadians: fov, projection: .perspective)
        let after = try XCTUnwrap(project(sampler, moved))
        let expected = before + normalized(SIMD2<Float>(40, -25))
        XCTAssertEqual(after.x, expected.x, accuracy: 1e-3)
        XCTAssertEqual(after.y, expected.y, accuracy: 1e-3)
        XCTAssertEqual(moved.distance, camera.distance)
        XCTAssertEqual(moved.azimuthRadians, camera.azimuthRadians)
    }

    func testAPinchAndADragTogetherKeepTheGrabbedSpotUnderTheFingers() throws {
        let fingers = SIMD2<Float>(-0.3, -0.4)
        let spot = ReviewCameraNavigation.focusPoint(normalized: fingers, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .perspective, geometry: try floorOnly())
        var view = camera
        var fingersNow = fingers
        // Ten small steps of a pinch that also drifts, as real fingers do.
        for _ in 0..<10 {
            view = ReviewCameraNavigation.zoomed(view, scale: 0.93, about: spot)
            view = ReviewCameraNavigation.panned(view, byPoints: SIMD2<Float>(6, 4), grabbing: spot, viewportHeightPoints: height, verticalFOVRadians: fov, projection: .perspective)
            fingersNow += normalized(SIMD2<Float>(6, 4))
        }
        let onScreen = try XCTUnwrap(project(spot, view))
        XCTAssertEqual(onScreen.x, fingersNow.x, accuracy: 2e-3)
        XCTAssertEqual(onScreen.y, fingersNow.y, accuracy: 2e-3)
        XCTAssertLessThan(view.distance, camera.distance * 0.55)
    }

    func testADragInTheTopViewMovesThePlanAsFarAsTheFingers() throws {
        let top = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 10, azimuthRadians: 0, elevationRadians: 89 * .pi / 180)
        let corner = SIMD3<Float>(-4, 0, 3)
        let before = try XCTUnwrap(project(corner, top, .orthographic))
        let moved = ReviewCameraNavigation.panned(top, byPoints: SIMD2<Float>(-30, 50), grabbing: SIMD3<Float>(1, 2.5, 1), viewportHeightPoints: height, verticalFOVRadians: fov, projection: .orthographic)
        let after = try XCTUnwrap(project(corner, moved, .orthographic))
        let expected = before + normalized(SIMD2<Float>(-30, 50))
        XCTAssertEqual(after.x, expected.x, accuracy: 1e-3)
        XCTAssertEqual(after.y, expected.y, accuracy: 1e-3)
    }

    func testADragGrabbingAPointBehindTheCameraStillMovesSensibly() {
        let behind = camera.position + simd_normalize(camera.position - camera.target) * 2
        let moved = ReviewCameraNavigation.panned(camera, byPoints: SIMD2<Float>(100, 0), grabbing: behind, viewportHeightPoints: height, verticalFOVRadians: fov, projection: .perspective)
        let plain = ReviewCameraNavigation.panned(camera, byPoints: SIMD2<Float>(100, 0), grabbing: camera.target, viewportHeightPoints: height, verticalFOVRadians: fov, projection: .perspective)
        XCTAssertEqual(moved.target.x, plain.target.x, accuracy: 1e-4, "a point the camera can't see moves the room at its middle's depth")
        XCTAssertEqual(ReviewCameraNavigation.panned(camera, byPoints: SIMD2<Float>(100, 0), grabbing: camera.target, viewportHeightPoints: 0, verticalFOVRadians: fov, projection: .perspective), camera)
    }

    // MARK: Pinching out brings the room back (task 151: out about the fingers, the room ended small at one edge)

    func testPinchingOutBringsTheWholeRoomBackToTheMiddle() {
        let home = camera
        let corner = SIMD3<Float>(-3.5, 0, -2.5)
        var view = ReviewCameraNavigation.zoomed(camera, scale: 0.3, about: corner)
        let closeOffset = simd_distance(view.target, home.target)
        XCTAssertGreaterThan(closeOffset, 1)
        var halfway: Float?
        for _ in 0..<20 {
            view = ReviewCameraNavigation.zoomed(view, scale: 1.1, about: corner, home: home)
            if halfway == nil, view.distance > (home.distance + 3.6) / 2 { halfway = simd_distance(view.target, home.target) }
        }
        XCTAssertGreaterThanOrEqual(view.distance, home.distance)
        XCTAssertEqual(simd_distance(view.target, home.target), 0, accuracy: 1e-3, "the whole room is in the middle again")
        let middle = try? XCTUnwrap(halfway)
        XCTAssertLessThan(middle ?? .infinity, closeOffset)
        XCTAssertGreaterThan(middle ?? 0, 0.1, "the room comes back gradually, not at once")
    }

    func testASmallPinchOutUpCloseStillFeelsLikeTheFingers() throws {
        let corner = SIMD3<Float>(-3.5, 0, -2.5)
        let close = ReviewCameraNavigation.zoomed(camera, scale: 0.3, about: corner)
        let before = try XCTUnwrap(project(corner, close))
        let out = ReviewCameraNavigation.zoomed(close, scale: 1.05, about: corner, home: camera)
        let after = try XCTUnwrap(project(corner, out))
        let points = simd_length((after - before) / 2 * SIMD2<Float>(height * aspect, height))
        XCTAssertLessThan(points, 12, "the spot under the fingers barely moves on a small pinch out")
    }

    func testPastTheWholeRoomAPinchOutKeepsTheViewsMiddle() {
        var far = camera
        far.distance = 15
        far.target = camera.target + SIMD3<Float>(2, 0, 0)
        let out = ReviewCameraNavigation.zoomed(far, scale: 1.2, about: SIMD3<Float>(-3, 0, 2), home: camera)
        XCTAssertEqual(out.target, far.target, "no jump toward the middle once the whole room fits")
        XCTAssertEqual(out.distance, 18, accuracy: 1e-4)
    }

    func testPinchingInIgnoresTheWayHome() {
        let corner = SIMD3<Float>(-3.5, 0, -2.5)
        XCTAssertEqual(ReviewCameraNavigation.zoomed(camera, scale: 0.5, about: corner, home: camera), ReviewCameraNavigation.zoomed(camera, scale: 0.5, about: corner))
    }
}
