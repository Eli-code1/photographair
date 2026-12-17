import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 122's review: a spot on a shared wall is reached only from its own side; the green's height comes from the
/// probes only, the median for a few readings and one held median between two humps (the second review); a 3 cm band for a thing on the top; the big
/// arrow counts only the chevrons drawn; a small gap where two walls meet never lets the way's start through, and a
/// door is never narrowed; the sensor is drawn over the green. Made-up rooms and readings, none of the owner's.
final class GuideTask122ReviewTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                           dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
    }

    private func box(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, height / 2, z), dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    private func door(at z: Float, width: Float) throws -> RoomSurface {
        RoomSurface(kind: .door, transform: try transform(3, 1.0, z).rotatedAboutWorldY(radians: -.pi / 2),
                    dimensions: CodableVector3(x: width, y: 2.0, z: 0))
    }

    /// Two rooms 3 by 3 m side by side, one floor under both, the wall between them at x 3 made of `between` pieces.
    private func twoRooms(between: [(SIMD2<Float>, SIMD2<Float>)], doors: [RoomSurface], objects: [RoomObject]) throws -> RoomGeometry {
        var surfaces: [RoomSurface] = []
        for (a, b) in [(SIMD2<Float>(0, 0), SIMD2<Float>(6, 0)), (SIMD2(6, 0), SIMD2(6, 3)), (SIMD2(6, 3), SIMD2(0, 3)), (SIMD2(0, 3), SIMD2(0, 0))] + between {
            surfaces.append(try wall(from: a, to: b))
        }
        surfaces += doors
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(3, 0, 1.5, 1)
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 6, y: 3, z: 0)))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: date)
    }

    private func crossings(_ points: [SIMD3<Float>], _ geometry: RoomGeometry) -> Int {
        let pieces = SensorSpotGuide.wallPieces(in: geometry)
        return zip(points, points.dropFirst()).filter { a, b in
            pieces.contains { SensorSpotGuide.segmentsCross(SIMD2(a.x, a.z), SIMD2(b.x, b.z), $0.0, $0.1) }
        }.count
    }

    // MARK: - 1. A spot on a shared wall

    func testASpotOnTheWallBetweenTwoRoomsIsReachedThroughTheDoorNotFromBehindTheWall() throws {
        // A counter in room B against the wall between, the spot on it 25 cm from the wall; the person in room A
        // just behind the wall, half a metre from the spot as the crow flies.
        let counter = try box("storage", x: 3.3, z: 0.8, width: 0.55, depth: 0.9, height: 0.85)
        let geometry = try twoRooms(between: [(SIMD2(3, 0), SIMD2(3, 3))], doors: [try door(at: 2.6, width: 0.8)], objects: [counter])
        let spot = SIMD3<Float>(3.25, 0.85, 0.8)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: spot, targetObjectID: counter.id))
        let person = SIMD3<Float>(2.6, 1.3, 0.8)
        XCTAssertFalse(guide.isWithinReach(person), "a wall between: out of reach")
        let way = try XCTUnwrap(guide.way(from: person), "a way round through the door")
        XCTAssertEqual(crossings(way.points, geometry), 0)
        let end = try XCTUnwrap(way.points.last)
        XCTAssertGreaterThan(end.x, 3, "it ends in the spot's room")
        XCTAssertTrue(way.points.contains { $0.z > 2.0 }, "through the door: \(way.points)")
    }

    // MARK: - 2. The green's height

    private func foundTable() throws -> (live: MonitorSpotLiveTops, table: RoomObject, realTop: Float, places: [SIMD2<Float>]) {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let places: [SIMD2<Float>] = [SIMD2(1.05, 1.3), SIMD2(1.35, 1.65), SIMD2(1.65, 1.35), SIMD2(1.95, 1.7), SIMD2(1.2, 1.5), SIMD2(1.8, 1.5),
                                      SIMD2(1.5, 1.3), SIMD2(1.5, 1.7)]
        return (live, table, floorY + 0.75 - 0.02, places)
    }

    func testAThingUnderTheAimForASecondNeverLiftsTheGreen() throws {
        var (live, table, realTop, places) = try foundTable()
        for place in places { live.read(SIMD3(place.x, realTop, place.y), normal: up) }
        let before = try XCTUnwrap(live.state(of: table.id).drawnY)
        // A cutting board 3 cm high under the aim for a second, ten looks.
        for look in 0..<10 { live.read(SIMD3(1.4 + Float(look) * 0.03, realTop + 0.03, 1.5), normal: up, from: .aim) }
        XCTAssertEqual(try XCTUnwrap(live.state(of: table.id).drawnY), before, accuracy: 1e-5)
    }

    func testThreeReadingsWithOneHighGiveTheMiddleOne() throws {
        var (live, table, realTop, places) = try foundTable()
        live.read(SIMD3(places[0].x, realTop, places[0].y), normal: up)
        live.read(SIMD3(places[2].x, realTop, places[2].y), normal: up)
        live.read(SIMD3(places[3].x, realTop + 0.015, places[3].y), normal: up)
        XCTAssertEqual(try XCTUnwrap(live.state(of: table.id).drawnY), realTop, accuracy: 0.002, "the median, not lifted by the high one")
    }

    /// Second review of task 122: one held median, between the humps, never the lower hump (which sank the sensor into
    /// a thing 3 cm high, and hopped between them as their counts changed).
    func testTwoHumpsThreeCentimetresApartGiveOneHeightBetweenThem() throws {
        var (live, table, realTop, places) = try foundTable()
        // The table and, as often, something 3 cm high lying on half of it.
        for (index, place) in places.enumerated() {
            live.read(SIMD3(place.x, realTop + (index % 2 == 0 ? 0 : 0.03), place.y), normal: up)
            live.read(SIMD3(place.x + 0.04, realTop + (index % 2 == 0 ? 0.001 : 0.031), place.y), normal: up)
        }
        let drawn = try XCTUnwrap(live.state(of: table.id).drawnY)
        XCTAssertGreaterThanOrEqual(drawn, realTop - 0.001, "never under the table")
        XCTAssertLessThanOrEqual(drawn, realTop + 0.0155 + 0.001, "never past the middle of the two, held where it was read")
    }

    // MARK: - 3. The band for a thing on the top

    func testAThingThreeToFourCentimetresHighIsNeverTakenForTheTop() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let rectangle = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }?.rectangles.first)
        let level = rectangle.transform.position.y
        let point = SIMD3<Float>(rectangle.transform.position.x, level, rectangle.transform.position.z)
        XCTAssertEqual(SensorGhost.snapToGreenAboveMeters, 0.03, accuracy: 1e-6)
        let board = point + SIMD3(0, 0.035, 0)
        XCTAssertEqual(SensorGhost.standingPoint(board, spots: spots).y, board.y + SensorGhost.standLiftMeters(onDrawnGreen: false), accuracy: 1e-5,
                       "the sensor on the 3.5 cm board")
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = level
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.8), at: [LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.2...1.8)],
                          start: 0, seconds: 6)
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first { $0.objectID == table.id })
        XCTAssertEqual(live.placeHere(SIMD3(target.position.x, deskY + 0.035, target.position.z), on: target).y, deskY + 0.035, accuracy: 1e-5,
                       "Place Here stores it on the board too")
        XCTAssertEqual(live.placeHere(SIMD3(target.position.x, deskY + 0.025, target.position.z), on: target).y, deskY, accuracy: 1e-5,
                       "a reading 2.5 cm up is the table, for both")
    }

    // MARK: - 4. The big arrow counts only the chevrons drawn

    func testFacingAStretchWithNoChevronsTheBigArrowStillShows() throws {
        // The strip runs 2.5 m ahead of the person and turns right; its first 5 m (between a bed and a dresser, too
        // narrow for a chevron) has none, and the rest lies past the right edge of the screen.
        let strip: [SIMD3<Float>] = [SIMD3(0, 0.02, -0.5), SIMD3(0, 0.02, -3), SIMD3(8, 0.02, -3)]
        let camera = ViewCamera.looking(from: SIMD3(0, 1.3, 0), at: SIMD3(0, 0, -2.5), verticalFOVRadians: 0.9, viewportSize: SIMD2(1194, 834))
        let spot = SIMD3<Float>(8.5, 0.75, -3)
        XCTAssertNil(CO2GuideTurnCue.cue(camera: camera, strip: strip, spot: spot, isClose: false), "with chevrons there, no big arrow")
        let cue = try XCTUnwrap(CO2GuideTurnCue.cue(camera: camera, strip: strip, spot: spot, isClose: false, blocked: [0...5.2]))
        XCTAssertGreaterThan(cue.pointer.position.x, 1194 / 2, "on the right, toward the chevrons drawn")
        XCTAssertEqual(cue.kind, .toTheArrows)
        XCTAssertEqual(GuideStrip.visibleMeters(fromMeters: 0, toMeters: 7, blocked: [0...3.2]), 3.8, accuracy: 1e-4)
        XCTAssertEqual(GuideStrip.visibleMeters(fromMeters: 1, toMeters: 2, blocked: [0...3.2]), 0, accuracy: 1e-4)
    }

    // MARK: - 5. A gap where two walls meet, and a narrow door

    func testASmallGapInTheWallBetweenNeverLetsTheStartThrough() throws {
        // The wall between in two pieces with a 25 cm gap at z 1.5 (no door there), the door at its far end. The
        // person stands in a tub's box against the gap.
        let tub = try box("bathtub", x: 2.6, z: 1.0, width: 0.75, depth: 1.6, height: 0.55)
        let desk = try box("table", x: 0.35, z: 1.5, width: 0.6, depth: 1.0, height: 0.75)
        let geometry = try twoRooms(between: [(SIMD2(3, 0), SIMD2(3, 1.375)), (SIMD2(3, 1.625), SIMD2(3, 3))],
                                    doors: [try door(at: 2.6, width: 0.8)], objects: [tub, desk])
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(0.35, 0.75, 1.5), targetObjectID: desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(2.9, 1.3, 1.5)))
        XCTAssertTrue(way.points.dropFirst().allSatisfy { $0.x < 3 }, "never through the gap into the next room: \(way.points)")
    }

    func testANarrowDoorIsNeverNarrowedForTheStart() throws {
        // A 0.7 m door; the person stands in it by one jamb, the spot in the next room.
        let desk = try box("table", x: 5.65, z: 1.5, width: 0.6, depth: 1.0, height: 0.75)
        let geometry = try twoRooms(between: [(SIMD2(3, 0), SIMD2(3, 3))], doors: [try door(at: 1.5, width: 0.7)], objects: [desk])
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(5.65, 0.75, 1.5), targetObjectID: desk.id))
        for z: Float in [1.25, 1.75] {
            let way = try XCTUnwrap(guide.way(from: SIMD3(3.0, 1.3, z)))
            XCTAssertFalse(way.isStraightLine, "through the door as any way, from z \(z)")
            XCTAssertEqual(crossings(way.points, geometry), 0)
        }
    }

    // MARK: - 6. A spot reached only by the narrow way

    func testASpotReachedOnlyThroughANarrowGapIsLedToNotStoppedShortOf() throws {
        // A cabinet against the north wall, the spot near its west end, and a bed 40 cm in front of it: only the
        // narrow way (`tightFurnitureClearanceMeters`) gets within reach of the spot.
        var surfaces: [RoomSurface] = []
        for (a, b) in [(SIMD2<Float>(0, 0), SIMD2<Float>(4, 0)), (SIMD2(4, 0), SIMD2(4, 4)), (SIMD2(4, 4), SIMD2(0, 4)), (SIMD2(0, 4), SIMD2(0, 0))] {
            surfaces.append(try wall(from: a, to: b))
        }
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(2, 0, 2, 1)
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 4, y: 4, z: 0)))
        let cabinet = try box("storage", x: 0.5, z: 0.25, width: 1.0, depth: 0.5, height: 0.75)
        let bed = try box("bed", x: 1.25, z: 1.95, width: 2.5, depth: 2.1, height: 0.6)
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [cabinet, bed], capturedAt: date)
        let spot = SIMD3<Float>(0.3, 0.75, 0.25)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: spot, targetObjectID: cabinet.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(3.5, 1.3, 0.4)))
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), SIMD2(spot.x, spot.z)), SensorSpotGuideConstants.reachMeters + 1e-3,
                                 "on into the narrow gap to the spot, not stopped a metre short: \(way.points)")
    }

    // MARK: - 7. The sensor is drawn over the green

    func testTheSensorIsDrawnAfterTheGreenWhichWritesNoDepth() {
        let order = MonitorTableDrawOrder.allCases
        XCTAssertEqual(order.first, .greenFill)
        for part in [MonitorTableDrawOrder.sensorBody, .sensorScreen] {
            XCTAssertGreaterThan(part.rawValue, MonitorTableDrawOrder.greenFill.rawValue)
            XCTAssertGreaterThan(part.rawValue, MonitorTableDrawOrder.greenEdge.rawValue)
        }
        XCTAssertFalse(MonitorPlacementSpots.greenWritesDepth, "so the sensor standing under the lifted green shows whole")
        XCTAssertLessThan(SensorGhost.standLiftMeters(onDrawnGreen: true), MonitorPlacementSpots.drawingLiftMeters, "under the green's fill")
    }
}
