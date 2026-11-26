import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 104 (the owner, build 97: "I struggled to find where the green box was. Maybe add animated chevrons that point
/// you through the directions to get to where the green box is if it's around a corner"). A made-up flat, not the
/// owner's: a hall (x 0 to 4) and a bathroom (x 4 to 7), both 3 m deep, joined by a door near the back of the wall
/// between them. The green spot lies on a vanity in the bathroom, around the corner from someone in the hall.
final class SensorSpotGuideTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        let turn = -atan2(along.y, along.x)
        return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: turn),
                           dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
    }

    /// The door between the rooms: in the wall at x = 4, z 2.0 to 2.8.
    private let doorMiddle = SIMD2<Float>(4, 2.4)
    private let doorWidth: Float = 0.8
    /// The middle of the vanity's green.
    private let spot = SIMD3<Float>(6.6, 0.85, 0.5)

    private func flatGeometry(doorKind: SurfaceKind = .door) throws -> RoomGeometry {
        var surfaces = [
            try wall(from: SIMD2(0, 0), to: SIMD2(7, 0)),
            try wall(from: SIMD2(7, 0), to: SIMD2(7, 3)),
            try wall(from: SIMD2(7, 3), to: SIMD2(0, 3)),
            try wall(from: SIMD2(0, 3), to: SIMD2(0, 0)),
            try wall(from: SIMD2(4, 0), to: SIMD2(4, 3)),
            RoomSurface(kind: .floor, transform: try flat(3.5, 0, 1.5), dimensions: CodableVector3(x: 7, y: 3, z: 0)),
        ]
        surfaces.append(RoomSurface(kind: doorKind, transform: try transform(doorMiddle.x, 1.0, doorMiddle.y).rotatedAboutWorldY(radians: -.pi / 2),
                                    dimensions: CodableVector3(x: doorWidth, y: 2.0, z: 0)))
        // The vanity against the bathroom's front wall, and a toilet beside it on the way.
        let vanity = RoomObject(category: "storage", transform: try transform(6.5, 0.425, 0.3), dimensions: CodableVector3(x: 0.9, y: 0.85, z: 0.55))
        let toilet = RoomObject(category: "toilet", transform: try transform(5.4, 0.4, 0.35), dimensions: CodableVector3(x: 0.45, y: 0.8, z: 0.7))
        // A tall cabinet in the hall that the way has to go around.
        let cabinet = RoomObject(category: "storage", transform: try transform(2.5, 1.0, 1.5), dimensions: CodableVector3(x: 0.6, y: 2.0, z: 1.2))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [vanity, toilet, cabinet], capturedAt: date)
    }

    private func guide() throws -> SensorSpotGuide {
        try XCTUnwrap(SensorSpotGuide(geometry: try flatGeometry(), target: spot))
    }

    private func crossesAWall(_ a: SIMD3<Float>, _ b: SIMD3<Float>, in geometry: RoomGeometry) -> Bool {
        SensorSpotGuide.wallPieces(in: geometry).contains { SensorSpotGuide.segmentsCross(SIMD2(a.x, a.z), SIMD2(b.x, b.z), $0.0, $0.1) }
    }

    // MARK: - The way

    func testTheWayGoesThroughTheDoorAroundTheCornerToTheSpot() throws {
        let geometry = try flatGeometry()
        let guide = try guide()
        let person = SIMD3<Float>(1.0, 1.3, 1.0)
        XCTAssertFalse(guide.hasClearView(from: person), "the wall between the rooms is in the way")
        let way = try XCTUnwrap(guide.way(from: person))
        XCTAssertEqual(way.points.first.map { SIMD2($0.x, $0.z) }, SIMD2(1.0, 1.0), "it starts at the person's feet")
        for point in way.points { XCTAssertEqual(point.y, 0, accuracy: 1e-5, "on the floor") }
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), SIMD2(spot.x, spot.z)), SensorSpotGuideConstants.reachMeters + 1e-3)
        for (a, b) in zip(way.points, way.points.dropFirst()) {
            XCTAssertFalse(crossesAWall(a, b, in: geometry), "\(a) to \(b) crosses a wall")
        }
        // It crosses the wall between the rooms inside the door.
        let crossing = try XCTUnwrap(zip(way.points, way.points.dropFirst()).first { $0.0.x < 4 && $0.1.x >= 4 })
        let t = (4 - crossing.0.x) / (crossing.1.x - crossing.0.x)
        let z = crossing.0.z + (crossing.1.z - crossing.0.z) * t
        XCTAssertEqual(z, doorMiddle.y, accuracy: doorWidth / 2)
        XCTAssertGreaterThan(way.points.count, 2, "around the corner, not straight")
    }

    func testTheWayKeepsClearOfFurniture() throws {
        let geometry = try flatGeometry()
        let guide = try guide()
        let way = try XCTUnwrap(guide.way(from: SIMD3(1.0, 1.3, 1.5)))
        let footprints = SensorSpotGuide.footprints(in: geometry, floorY: 0)
        for (a, b) in zip(way.points, way.points.dropFirst()) {
            for step in 0...20 {
                let point = a + (b - a) * (Float(step) / 20)
                for footprint in footprints {
                    XCTAssertGreaterThan(footprint.distance(to: SIMD2(point.x, point.z)), 0, "through furniture at \(point)")
                }
            }
        }
    }

    func testChevronsLieEvenlyAlongTheWayPointingOn() throws {
        let way = try XCTUnwrap(try guide().way(from: SIMD3(1.0, 1.3, 1.0)))
        XCTAssertFalse(way.chevrons.isEmpty)
        XCTAssertLessThanOrEqual(way.chevrons.count, SensorSpotGuideConstants.maximumChevrons)
        XCTAssertEqual(way.chevrons[0].distanceAlongMeters, SensorSpotGuideConstants.firstChevronMeters, accuracy: 1e-4)
        for (a, b) in zip(way.chevrons, way.chevrons.dropFirst()) {
            XCTAssertEqual(b.distanceAlongMeters - a.distanceAlongMeters, SensorSpotGuideConstants.chevronSpacingMeters, accuracy: 1e-4)
        }
        for chevron in way.chevrons {
            XCTAssertEqual(chevron.position.y, SensorSpotGuideConstants.liftMeters, accuracy: 1e-5)
            XCTAssertLessThanOrEqual(chevron.distanceAlongMeters, way.lengthMeters + 1e-4)
        }
        // The first leg heads from the hall toward the door: to larger x and z.
        let first = way.chevrons[0]
        XCTAssertGreaterThan(cos(first.heading), 0)
        XCTAssertGreaterThan(sin(first.heading), 0)
        // The last chevron points along the last leg.
        let last = try XCTUnwrap(way.chevrons.last)
        let legs = zip(way.points, way.points.dropFirst()).map { atan2($0.1.z - $0.0.z, $0.1.x - $0.0.x) }
        XCTAssertTrue(legs.contains { abs($0 - last.heading) < 1e-4 })
    }

    func testNoWayWhenThePersonCanReachTheSpotOrWithoutAScan() throws {
        XCTAssertNil(try guide().way(from: SIMD3(6.6, 1.3, 1.0)))
        XCTAssertNil(SensorSpotGuide(geometry: nil, target: spot))
    }

    func testAnOpeningLetsTheWayAndTheViewThroughLikeADoor() throws {
        let geometry = try flatGeometry(doorKind: .opening)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: spot))
        XCTAssertNotNil(guide.way(from: SIMD3(1.0, 1.3, 1.0)))
        XCTAssertTrue(guide.hasClearView(from: SIMD3(3.5, 1.3, 2.4)), "looking through the doorway")
        // A window is no way through.
        let windowed = try flatGeometry(doorKind: .window)
        XCTAssertNil(try XCTUnwrap(SensorSpotGuide(geometry: windowed, target: spot)).way(from: SIMD3(1.0, 1.3, 1.0)))
    }

    // MARK: - When the guide shows

    func testTheGuideGoesOnceTheSpotIsOnScreenNearAndNothingIsBetween() throws {
        let guide = try guide()
        let inTheBathroom = SIMD3<Float>(5.5, 1.3, 1.5)
        XCTAssertTrue(guide.hasClearView(from: inTheBathroom))
        XCTAssertFalse(guide.showsWay(from: inTheBathroom, spotOnScreen: true))
        XCTAssertTrue(guide.showsWay(from: inTheBathroom, spotOnScreen: false), "off the screen: the way shows")
        XCTAssertTrue(guide.showsWay(from: SIMD3(4.4, 1.3, 2.9), spotOnScreen: true), "far: the way shows")
        // A spot just behind the wall between the rooms, a metre away: on the screen through the wall, still the way.
        let nearTheWall = try XCTUnwrap(SensorSpotGuide(geometry: try flatGeometry(), target: SIMD3(4.6, 0.85, 1.0)))
        XCTAssertTrue(nearTheWall.showsWay(from: SIMD3(3.6, 1.3, 1.0), spotOnScreen: true), "behind a wall: the way shows")
    }

    // MARK: - The arrow at the screen's edge

    /// A camera at the origin looking along -z, its screen 1000 by 750 points.
    private let camera = ViewCamera(cameraToWorld: matrix_identity_float4x4, verticalFOVRadians: .pi / 3, viewportSize: SIMD2(1000, 750))

    func testNoArrowWhileTheSpotIsOnTheScreen() {
        XCTAssertNil(SensorSpotGuide.edgeArrow(toward: SIMD3(0.3, -0.2, -3), camera: camera))
    }

    func testTheArrowSitsAtTheEdgeTowardTheSpot() throws {
        let right = try XCTUnwrap(SensorSpotGuide.edgeArrow(toward: SIMD3(6, 0, -1), camera: camera))
        XCTAssertEqual(right.position.x, 1000 - SensorSpotGuideConstants.edgeInsetPoints, accuracy: 0.01)
        XCTAssertEqual(right.position.y, 375, accuracy: 0.01)
        XCTAssertEqual(right.angle, 0, accuracy: 1e-4)
        let below = try XCTUnwrap(SensorSpotGuide.edgeArrow(toward: SIMD3(0, -6, -1), camera: camera))
        XCTAssertEqual(below.position.y, 750 - SensorSpotGuideConstants.edgeInsetPoints, accuracy: 0.01)
        XCTAssertEqual(below.angle, .pi / 2, accuracy: 1e-4, "pointing down")
    }

    func testASpotBehindIsTurnedToByItsSide() throws {
        let behindLeft = try XCTUnwrap(SensorSpotGuide.edgeArrow(toward: SIMD3(-3, 0, 2), camera: camera))
        XCTAssertEqual(behindLeft.position.x, SensorSpotGuideConstants.edgeInsetPoints, accuracy: 0.01)
        XCTAssertEqual(abs(behindLeft.angle), .pi, accuracy: 1e-4)
        // The guide's design: a spot straight behind sits at the bottom middle, pointing down and around.
        let straightBehind = try XCTUnwrap(SensorSpotGuide.edgeArrow(toward: SIMD3(0, 0, 3), camera: camera))
        XCTAssertEqual(straightBehind.angle, .pi / 2, accuracy: 1e-4)
        XCTAssertEqual(straightBehind.position.x, 500, accuracy: 0.01)
    }

    // MARK: - The target

    func testTheTargetIsTheMiddleOfTheBestPatchOrTheMarkedSpot() throws {
        // Two patches on one top; the best one's points along a line, its middle cell in the middle.
        let id = UUID()
        let line = (0..<5).map { SIMD3<Float>(1 + Float($0) * 0.05, 0.75, 2) }
        let small = MonitorPlacementPatch(objectID: id, topY: 0.75, rectangles: [], points: [SIMD3(3, 0.75, 2)], areaSquareMeters: 0.0025, outline: [], isBest: false)
        let best = MonitorPlacementPatch(objectID: id, topY: 0.75, rectangles: [], points: line, areaSquareMeters: 0.0125, outline: [], isBest: true)
        XCTAssertEqual(SensorSpotGuide.target(of: MonitorPlacementSpots(patches: [small, best], fallback: nil)), line[2])
        let square = MonitorPlacementPatch.Rectangle(transform: try transform(1, 0, 1), width: 0.2, depth: 0.2)
        let check = MonitorPlacementCheck.check(position: CodableVector3(SIMD3(1, 0, 1)), statedHeightMeters: nil, geometry: nil, vents: [])
        let fallback = MonitorPlacementSpots.Fallback(position: SIMD3(1, 0, 1), objectID: nil, check: check, rectangle: square)
        XCTAssertEqual(SensorSpotGuide.target(of: MonitorPlacementSpots(patches: [], fallback: fallback)), SIMD3(1, 0, 1))
        XCTAssertNil(SensorSpotGuide.target(of: MonitorPlacementSpots(patches: [], fallback: nil)))
    }

    // MARK: - The walking path of the guide's first version

    /// The flat with a second door in its outer wall at x = 0, z 1.0 to 1.8, out to a corridor.
    private func flatWithAnOuterDoor() throws -> RoomGeometry {
        var geometry = try flatGeometry()
        geometry.surfaces.append(RoomSurface(kind: .door, transform: try transform(0, 1.0, 1.4).rotatedAboutWorldY(radians: -.pi / 2),
                                             dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0)))
        return geometry
    }

    func testFromTheCorridorTheWayStartsAtTheNearestDoorAndTheArrowPointsThere() throws {
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: try flatWithAnOuterDoor(), target: spot))
        let person = SIMD3<Float>(-1.0, 1.3, 1.4)
        let way = try XCTUnwrap(guide.way(from: person))
        XCTAssertTrue(way.startsAtADoor)
        let start = try XCTUnwrap(way.points.first)
        XCTAssertLessThan(simd_distance(SIMD2(start.x, start.z), SIMD2(0, 1.4)), 0.5, "just inside the door")
        XCTAssertGreaterThan(start.x, 0, "inside the room")
        XCTAssertEqual(guide.arrowTarget(from: person, way: way), start)
        let inside = try XCTUnwrap(guide.way(from: SIMD3(1.0, 1.3, 1.0)))
        XCTAssertFalse(inside.startsAtADoor)
    }

    /// Task 116: the way starts at the person's feet and goes on from the nearest free floor (build 99 started it at
    /// the free floor, so the person stood off the way and it was made again every second).
    func testFromInsideAFurnitureBoxTheWayGoesOnFromTheNearestFreeFloor() throws {
        let geometry = try flatGeometry()
        let guide = try guide()
        // In the middle of the hall's cabinet, whose box the scan made too big.
        let way = try XCTUnwrap(guide.way(from: SIMD3(2.5, 1.3, 1.5)))
        XCTAssertEqual(way.points.first.map { SIMD2($0.x, $0.z) }, SIMD2(2.5, 1.5), "from the feet")
        let next = way.points[1]
        let cabinet = try XCTUnwrap(SensorSpotGuide.footprints(in: geometry, floorY: 0).first { simd_distance($0.center, SIMD2(2.5, 1.5)) < 0.01 })
        XCTAssertGreaterThan(cabinet.distance(to: SIMD2(next.x, next.z)), 0, "then out of the box")
    }

    func testNoWayWhenNoDoorJoinsTheRooms() throws {
        var geometry = try flatGeometry()
        geometry.surfaces.removeAll { $0.kind == .door }
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: spot))
        XCTAssertNil(guide.way(from: SIMD3(1.0, 1.3, 1.0)))
        XCTAssertEqual(guide.arrowTarget(from: SIMD3(1.0, 1.3, 1.0), way: nil), spot, "the arrow still leads in a straight line")
    }

    func testTheWayGoesAroundABedWithRoomToWalk() throws {
        // One room 5 by 4 m, a bed across its middle between the person and a desk.
        let walls = [
            try wall(from: SIMD2(0, 0), to: SIMD2(5, 0)), try wall(from: SIMD2(5, 0), to: SIMD2(5, 4)),
            try wall(from: SIMD2(5, 4), to: SIMD2(0, 4)), try wall(from: SIMD2(0, 4), to: SIMD2(0, 0)),
        ]
        let floor = RoomSurface(kind: .floor, transform: try flat(2.5, 0, 2), dimensions: CodableVector3(x: 5, y: 4, z: 0))
        let bed = RoomObject(category: "bed", transform: try transform(2.5, 0.3, 2.0), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.6))
        let desk = RoomObject(category: "table", transform: try transform(4.5, 0.375, 2), dimensions: CodableVector3(x: 0.6, y: 0.75, z: 1.2))
        let geometry = RoomGeometry(source: .fixture, surfaces: walls + [floor], objects: [bed, desk], capturedAt: date)
        let target = SIMD3<Float>(4.5, 0.75, 2)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: target, targetObjectID: desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(0.6, 1.3, 2)))
        let bedPrint = try XCTUnwrap(SensorSpotGuide.footprints(in: geometry, floorY: 0).first { simd_distance($0.center, SIMD2(2.5, 2)) < 0.01 })
        for (a, b) in zip(way.points, way.points.dropFirst()) {
            for step in 0...20 {
                let point = a + (b - a) * (Float(step) / 20)
                XCTAssertGreaterThan(bedPrint.distance(to: SIMD2(point.x, point.z)), SensorSpotGuideConstants.furnitureClearanceMeters - 0.08, "too close to the bed at \(point)")
            }
        }
        // It ends about half a metre before the desk's nearest edge.
        let end = try XCTUnwrap(way.points.last)
        let deskPrint = try XCTUnwrap(SensorSpotGuide.footprints(in: geometry, floorY: 0).first { simd_distance($0.center, SIMD2(4.5, 2)) < 0.01 })
        XCTAssertLessThanOrEqual(deskPrint.distance(to: SIMD2(end.x, end.z)), SensorSpotGuideConstants.endBeforeTopMeters + 1e-3)
    }

    func testLookingAheadAlongTheWayBeforeAndAfterACorner() throws {
        let way = SensorSpotWay(points: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 3)], chevrons: [])
        XCTAssertEqual(way.lookAhead(from: SIMD3(0, 1.3, 0), meters: 1.5), SIMD3(1, 0, 0.5), "around the corner")
        let after = way.lookAhead(from: SIMD3(1.2, 1.3, 0.3), meters: 1.5)
        XCTAssertEqual(after.x, 1, accuracy: 1e-5)
        XCTAssertEqual(after.z, 1.8, accuracy: 1e-5)
        XCTAssertEqual(way.lookAhead(from: SIMD3(1, 1.3, 2.9), meters: 1.5), SIMD3(1, 0, 3), "held at the end")
        let progress = way.progress(of: SIMD3(1.2, 1.3, 0.3))
        XCTAssertEqual(progress.meters, 1.3, accuracy: 1e-5)
        XCTAssertEqual(progress.offMeters, 0.2, accuracy: 1e-5)
    }

    func testTheArrowPointsAtTheSpotInSightAndAlongTheWayAroundACorner() throws {
        let guide = try guide()
        let inTheBathroom = SIMD3<Float>(5.5, 1.3, 2.0)
        XCTAssertEqual(guide.arrowTarget(from: inTheBathroom, way: guide.way(from: inTheBathroom)), spot)
        let inTheHall = SIMD3<Float>(1.0, 1.3, 1.0)
        let way = try XCTUnwrap(guide.way(from: inTheHall))
        XCTAssertEqual(guide.arrowTarget(from: inTheHall, way: way), way.lookAhead(from: inTheHall, meters: SensorSpotGuideConstants.lookAheadMeters))
    }
}
