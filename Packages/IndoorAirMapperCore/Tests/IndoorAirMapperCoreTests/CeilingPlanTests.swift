import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 45, point 2: the ceiling is seen when it is the target. Its outline and a fine grid, the
/// vents on it, and "Top" as a plan without perspective, so the ceiling lies on the floor plan.
final class CeilingPlanTests: XCTestCase {
    private let bundle = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))

    // MARK: The plan of the ceiling

    func testTheOutlineIsTheTopOfTheWalls() throws {
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: bundle.geometry, hvac: bundle.annotations.hvac))
        XCTAssertEqual(plan.y, 3, accuracy: 1e-4)
        XCTAssertEqual(plan.outline.count, 4)
        for segment in plan.outline {
            XCTAssertEqual(segment.start.y, 3, accuracy: 1e-4)
            XCTAssertEqual(segment.end.y, 3, accuracy: 1e-4)
        }
        let length = plan.outline.map { simd_distance($0.start, $0.end) }.reduce(0, +)
        XCTAssertEqual(length, 28, accuracy: 1e-3, "8 by 6 m")
    }

    func testTheGridIsFineAndStaysInsideTheWalls() throws {
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: bundle.geometry, hvac: []))
        XCTAssertEqual(CeilingPlan.gridSpacingMeters, 0.5)
        // Lines at x = -3.5 ... 3.5 (15) and z = -2.5 ... 2.5 (11), each wall to wall.
        XCTAssertEqual(plan.grid.count, 15 + 11)
        for segment in plan.grid {
            XCTAssertEqual(segment.start.y, 3, accuracy: 1e-4)
            for point in [segment.start, segment.end] {
                XCTAssertLessThanOrEqual(abs(point.x), 4 + 1e-3)
                XCTAssertLessThanOrEqual(abs(point.z), 3 + 1e-3)
            }
        }
    }

    /// In an L-shaped room no grid line crosses the corner that is cut away.
    func testTheGridFollowsAnLShapedRoom() throws {
        let outline: [SIMD2<Float>] = [SIMD2(-4, -3), SIMD2(4, -3), SIMD2(4, 0), SIMD2(0, 0), SIMD2(0, 3), SIMD2(-4, 3)]
        let walls = try zip(outline, outline.dropFirst() + [outline[0]]).map { a, b -> RoomSurface in
            let middle = (a + b) / 2
            let along = b - a
            return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, 1.5, middle.y), width: simd_length(along), height: 3, yaw: atan2(along.x, along.y) + .pi / 2)
        }
        let geometry = RoomGeometry(source: .fixture, surfaces: walls, objects: [], capturedAt: Date(timeIntervalSince1970: 0))
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: geometry, hvac: []))
        for segment in plan.grid {
            let middle = (segment.start + segment.end) / 2
            XCTAssertFalse(middle.x > 0.01 && middle.z > 0.01, "a grid line in the cut away corner: \(segment)")
        }
        XCTAssertTrue(plan.grid.contains { $0.start.x > 0.1 }, "the part at +X has lines")
    }

    func testTheVentsOnTheCeilingAreTheOnesDrawnOnIt() throws {
        var vents = bundle.annotations.hvac
        let onCeiling = try XCTUnwrap(vents.first)
        var wallVent = try XCTUnwrap(vents.last)
        wallVent.transform = try SpatialTransform.planeAligned(center: SIMD3(4, 1.2, 0), normal: SIMD3(-1, 0, 0))
        wallVent.surfaceNormal = CodableVector3(SIMD3<Float>(-1, 0, 0))
        vents[vents.count - 1] = wallVent
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: bundle.geometry, hvac: vents))
        XCTAssertTrue(plan.ventIDs.contains(onCeiling.id))
        XCTAssertFalse(plan.ventIDs.contains(wallVent.id))
    }

    /// Task 55 (review B, minor 11): a vent that faces down well below the ceiling (a soffit) is not
    /// drawn on the ceiling plane.
    func testAVentFacingDownWellBelowTheCeilingIsNotOnIt() throws {
        var vents = bundle.annotations.hvac
        var soffit = try XCTUnwrap(vents.last)
        let ceilingY = try XCTUnwrap(bundle.geometry.ceilingY)
        soffit.transform = try SpatialTransform.planeAligned(center: SIMD3(1, ceilingY - 0.6, 0), normal: SIMD3(0, -1, 0))
        soffit.surfaceNormal = CodableVector3(SIMD3<Float>(0, -1, 0))
        vents[vents.count - 1] = soffit
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: bundle.geometry, hvac: vents))
        XCTAssertFalse(plan.ventIDs.contains(soffit.id))
    }

    /// A damaged room-geometry.json can hold walls any distance apart. A grid at every half meter of a room 100 km across
    /// was 400,000 lines for Review in 3D to draw, so past `maximumGridLinesPerAxis` the ceiling shows its outline only.
    func testAHugeRoomGetsItsOutlineButNoGrid() throws {
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: squareRoom(side: 100_000, center: .zero), hvac: []))
        XCTAssertEqual(plan.outline.count, 4)
        XCTAssertTrue(plan.grid.isEmpty, "\(plan.grid.count) grid lines")
    }

    /// Far from the start the steps of half a meter are lost in the numbers, and the grid's count never moved on.
    func testARoomFarAwayGetsItsOutlineButNoGrid() throws {
        let plan = try XCTUnwrap(CeilingPlan.plan(geometry: squareRoom(side: 100_000, center: SIMD2(1e8, 1e8)), hvac: []))
        XCTAssertEqual(plan.outline.count, 4)
        XCTAssertTrue(plan.grid.isEmpty)
    }

    private func squareRoom(side: Float, center: SIMD2<Float>) throws -> RoomGeometry {
        let half = side / 2
        let outline: [SIMD2<Float>] = [SIMD2(-half, -half), SIMD2(half, -half), SIMD2(half, half), SIMD2(-half, half)].map { $0 + center }
        let walls = try zip(outline, outline.dropFirst() + [outline[0]]).map { a, b -> RoomSurface in
            let middle = (a + b) / 2
            let along = b - a
            return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, 1.5, middle.y), width: simd_length(along), height: 3, yaw: atan2(along.x, along.y) + .pi / 2)
        }
        return RoomGeometry(source: .fixture, surfaces: walls, objects: [], capturedAt: Date(timeIntervalSince1970: 0))
    }

    func testNoPlanWithoutWalls() {
        let empty = RoomGeometry(source: .fixture, surfaces: [], objects: [], capturedAt: Date(timeIntervalSince1970: 0))
        XCTAssertNil(CeilingPlan.plan(geometry: empty, hvac: []))
    }

    // MARK: Top without perspective

    private let aspect: Float = 1.4
    private let fov: Float = 50 * .pi / 180

    private func topCamera(_ projection: ReviewProjection) -> OrbitCamera {
        ReviewCameraFraming.camera(boundsMin: SIMD3(-4, 0, -3), boundsMax: SIMD3(4, 3, 3), viewportAspect: aspect, verticalFOVRadians: fov, topView: true, projection: projection)
    }

    func testInTopTheCeilingLiesOnTheFloorPlanNotMirrored() throws {
        let camera = topCamera(.orthographic)
        for (x, z) in [(Float(-3.9), Float(-2.9)), (3.9, 2.9), (2, -1)] {
            let floor = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(x, 0, z), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
            let ceiling = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(x, 3, z), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
            XCTAssertEqual(floor.x, ceiling.x, accuracy: 1e-3)
            XCTAssertEqual(floor.y, ceiling.y, accuracy: 3e-3)
        }
        // Not mirrored: +X is to the right on screen for the ceiling as for the floor.
        let left = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(-2, 3, 0), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
        let right = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(2, 3, 0), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
        XCTAssertLessThan(left.x, right.x)
        // With perspective the ceiling corner is further out than the floor corner: the walls lean.
        let perspective = topCamera(.perspective)
        let floorCorner = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(3.9, 0, 2.9), camera: perspective, viewportAspect: aspect, verticalFOVRadians: fov))
        let ceilingCorner = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(3.9, 3, 2.9), camera: perspective, viewportAspect: aspect, verticalFOVRadians: fov))
        XCTAssertGreaterThan(abs(ceilingCorner.x), abs(floorCorner.x) + 0.01)
    }

    func testTheOrthographicRaysAreParallelAndMeetWhatIsProjected() throws {
        let camera = topCamera(.orthographic)
        let a = ReviewCameraFraming.ray(throughNormalized: SIMD2(-0.5, 0.3), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic)
        let b = ReviewCameraFraming.ray(throughNormalized: SIMD2(0.6, -0.4), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic)
        XCTAssertEqual(simd_dot(a.direction, b.direction), 1, accuracy: 1e-5)
        XCTAssertGreaterThan(simd_distance(a.origin, b.origin), 1)
        let point = a.origin + a.direction * 7
        let back = try XCTUnwrap(ReviewCameraFraming.project(point, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
        XCTAssertEqual(back.x, -0.5, accuracy: 1e-4)
        XCTAssertEqual(back.y, 0.3, accuracy: 1e-4)
    }

    /// Zoomed in, the camera target is low in the room; a plan still sees and reaches the ceiling.
    func testAZoomedInPlanStillStartsAboveTheCeiling() throws {
        var camera = topCamera(.orthographic)
        camera.distance = 0.5
        let ray = ReviewCameraFraming.ray(throughNormalized: .zero, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic)
        XCTAssertGreaterThan(ray.origin.y, 10)
        let landed = PlacementTargeting.target(origin: ray.origin, direction: ray.direction, surface: .ceiling, geometry: bundle.geometry, isPlanView: true)
        guard case .hit(let hit) = landed else { return XCTFail("\(landed)") }
        XCTAssertEqual(hit.position.y, 3, accuracy: 1e-4)
        XCTAssertNotNil(ReviewCameraFraming.project(SIMD3(0, 3, 0), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
        XCTAssertEqual(ReviewCameraFraming.orthographicCameraPosition(camera: camera).y, ray.origin.y, accuracy: 0.5)
    }

    func testTheOrthographicTopFillsTheView() throws {
        let camera = topCamera(.orthographic)
        var largest: Float = 0
        for x in [Float(-4), 4] {
            for y in [Float(0), 3] {
                for z in [Float(-3), 3] {
                    let point = try XCTUnwrap(ReviewCameraFraming.project(SIMD3(x, y, z), camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: .orthographic))
                    largest = max(largest, abs(point.x), abs(point.y))
                }
            }
        }
        XCTAssertEqual(largest, ReviewCameraFraming.fillFraction, accuracy: 0.01)
        // RealityKit's orthographic `scale` is half the height of the view in meters: with the full
        // height the simulator drew the plan at half the size the taps expect (task 45 screenshot).
        XCTAssertEqual(ReviewCameraFraming.orthographicScale(camera: camera, verticalFOVRadians: fov), camera.distance * tan(fov / 2), accuracy: 1e-4)
        // Without perspective a point is the same size near and far.
        let near = ReviewCameraFraming.metersPerPoint(atDistance: 2, camera: camera, viewportHeightPoints: 800, verticalFOVRadians: fov, projection: .orthographic)
        let far = ReviewCameraFraming.metersPerPoint(atDistance: 9, camera: camera, viewportHeightPoints: 800, verticalFOVRadians: fov, projection: .orthographic)
        XCTAssertEqual(near, far, accuracy: 1e-6)
        XCTAssertLessThan(ReviewCameraFraming.metersPerPoint(atDistance: 2, camera: camera, viewportHeightPoints: 800, verticalFOVRadians: fov, projection: .perspective), far)
    }

    /// Task 55 (review B, minor 5): a ghost on a wall switched to "Ceiling" lands on the ceiling
    /// above a point a little inside the room, not above the wall line.
    func testAGhostOnAWallSwitchedToTheCeilingLandsInsideTheWalls() throws {
        let wall = try XCTUnwrap(bundle.geometry.surfaces.first { $0.kind == .wall })
        let hit = RoomModelHit(position: SIMD3(4, 1.5, 0), normal: SIMD3(-1, 0, 0), target: .surface(kind: .wall, id: wall.id), distance: 1)
        let point = PlacementTargeting.relandPoint(of: hit)
        XCTAssertEqual(point.x, 3.95, accuracy: 1e-4, "taken 5 cm into the room")
        let above = SIMD3<Float>(point.x, 8, point.z)
        let landed = PlacementTargeting.target(origin: above, direction: SIMD3(0, -1, 0), surface: .ceiling, geometry: bundle.geometry, isPlanView: true)
        guard case .hit = landed else { return XCTFail("\(landed)") }
    }
}
