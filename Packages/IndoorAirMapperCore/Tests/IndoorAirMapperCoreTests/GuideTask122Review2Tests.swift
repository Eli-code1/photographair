import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 122's second review: the green and the sensor stand on one held level, the median of the probes' readings,
/// moved only by a change that lasts; a spot on a box that reaches into its wall is reached from its own room; a wall
/// end is closed only toward another wall end or a door's side close by. Made-up rooms and readings, none of the
/// owner's.
final class GuideTask122Review2Tests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    // MARK: - 1. One held level

    private struct Table {
        var live: MonitorSpotLiveTops
        var id: UUID
        var realTop: Float
        var places: [SIMD2<Float>]
    }

    private func table() throws -> Table {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let places: [SIMD2<Float>] = [SIMD2(1.05, 1.3), SIMD2(1.35, 1.65), SIMD2(1.65, 1.35), SIMD2(1.95, 1.7), SIMD2(1.2, 1.5), SIMD2(1.8, 1.5),
                                      SIMD2(1.5, 1.3), SIMD2(1.5, 1.7)]
        return Table(live: MonitorSpotLiveTops(spots: spots, geometry: geometry), id: table.id, realTop: floorY + 0.75 - 0.02, places: places)
    }

    /// A probe reading every 0.1 s, going round the places, from `start` for `seconds`, at the height `height` gives
    /// for each reading's number; the drawn height after each.
    private func read(_ table: inout Table, from start: TimeInterval, seconds: TimeInterval, first: Int = 0,
                      height: (Int) -> Float) -> [(time: TimeInterval, y: Float?)] {
        var drawn: [(TimeInterval, Float?)] = []
        var count = first
        var now = start
        while now < start + seconds - 1e-9 {
            let place = table.places[count % table.places.count]
            table.live.read(SIMD3(place.x, height(count), place.y), normal: up, at: now)
            drawn.append((now, table.live.state(of: table.id).drawnY))
            count += 1
            now += 0.1
        }
        return drawn
    }

    func testTwoModesThreeAndAHalfCentimetresApartNeverHopInTwentySeconds() throws {
        var table = try table()
        let realTop = table.realTop
        let drawn = read(&table, from: 0, seconds: 20) { $0 % 2 == 0 ? realTop - 0.0175 : realTop + 0.0175 }
        let held = drawn.filter { $0.time >= 2 }.compactMap(\.y)
        XCTAssertFalse(held.isEmpty)
        XCTAssertLessThan((held.max() ?? 0) - (held.min() ?? 0), 1e-4, "one held level: no hop")
        XCTAssertEqual(held[held.count - 1], realTop, accuracy: 0.0175 + 1e-3, "within the readings, at most half way to a mode")
    }

    func testALowModeInAQuarterOfTheReadingsNeverFlipsIt() throws {
        var table = try table()
        let realTop = table.realTop
        let drawn = read(&table, from: 0, seconds: 20) { $0 % 4 == 3 ? realTop - 0.03 : realTop }
        let held = drawn.filter { $0.time >= 2 }.compactMap(\.y)
        XCTAssertLessThan((held.max() ?? 0) - (held.min() ?? 0), 1e-4)
        XCTAssertEqual(held[held.count - 1], realTop, accuracy: 0.002, "the median, on the top")
    }

    func testAMoveToATableTenCentimetresHigherIsFollowedWithinAboutTwoSeconds() throws {
        var table = try table()
        let realTop = table.realTop
        _ = read(&table, from: 0, seconds: 5) { _ in realTop }
        XCTAssertEqual(try XCTUnwrap(table.live.state(of: table.id).drawnY), realTop, accuracy: 1e-4)
        let after = read(&table, from: 5, seconds: 4, first: 50) { _ in realTop + 0.1 }
        let reached = after.first { ($0.y ?? 0) > realTop + 0.09 }
        XCTAssertNotNil(reached, "it follows")
        XCTAssertLessThanOrEqual((reached?.time ?? .infinity) - 5, 2.1, "within about 2 s")
    }

    func testAReadingWithinTheBandMovesTheHeldLevelOnlyWhenItLasts() throws {
        var table = try table()
        let realTop = table.realTop
        _ = read(&table, from: 0, seconds: 5) { _ in realTop }
        // The whole top reads 2.5 cm higher now: held for under 2 s, then followed.
        let after = read(&table, from: 5, seconds: 5, first: 50) { _ in realTop + 0.025 }
        let early = after.filter { $0.time < 6.4 }.compactMap(\.y)
        XCTAssertTrue(early.allSatisfy { abs($0 - realTop) < 1e-4 }, "held while it hasn't lasted")
        XCTAssertEqual(try XCTUnwrap(after.last?.y), realTop + 0.025, accuracy: 1e-3, "followed once it lasted")
    }

    func testTheSensorStandsOnTheHeldLevelWhateverTheAimReadsWithinTheBand() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
        let rectangle = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }?.rectangles.first)
        let level = rectangle.transform.position.y
        let point = SIMD3<Float>(rectangle.transform.position.x, level, rectangle.transform.position.z)
        let heights = stride(from: Float(-0.03), through: 0.029, by: 0.004).map { SensorGhost.standingPoint(point + SIMD3(0, $0, 0), spots: spots).y }
        XCTAssertLessThan((heights.max() ?? 0) - (heights.min() ?? 0), 1e-6, "the aim never sets its height on the top")
    }

    // MARK: - 2. A box that reaches into its wall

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

    private func room(_ walls: [(SIMD2<Float>, SIMD2<Float>)], doors: [RoomSurface] = [], objects: [RoomObject], floor: (x: Float, z: Float, width: Float, depth: Float)) throws -> RoomGeometry {
        var surfaces = try walls.map { try wall(from: $0.0, to: $0.1) } + doors
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(floor.x, 0, floor.z, 1)
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: floor.width, y: floor.depth, z: 0)))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: date)
    }

    private func crossings(_ points: [SIMD3<Float>], _ geometry: RoomGeometry) -> Int {
        let pieces = SensorSpotGuide.wallPieces(in: geometry)
        return zip(points, points.dropFirst()).filter { a, b in
            pieces.contains { SensorSpotGuide.segmentsCross(SIMD2(a.x, a.z), SIMD2(b.x, b.z), $0.0, $0.1) }
        }.count
    }

    func testACabinetWhoseBoxReachesIntoItsWallIsReachedFromItsOwnRoom() throws {
        // Two rooms side by side (x 0 to 3 and 3 to 6), a door at the far end of the wall between. In room A a
        // cabinet against the north wall (z 0) whose box reaches 3 cm, or 8 cm, past the wall; the spot near its back.
        for poke: Float in [0.03, 0.08] {
            let cabinet = try box("storage", x: 1.5, z: 0.3 - poke, width: 0.9, depth: 0.6, height: 0.85)
            let walls: [(SIMD2<Float>, SIMD2<Float>)] = [(SIMD2(0, 0), SIMD2(6, 0)), (SIMD2(6, 0), SIMD2(6, 3)), (SIMD2(6, 3), SIMD2(0, 3)),
                                                         (SIMD2(0, 3), SIMD2(0, 0)), (SIMD2(3, 0), SIMD2(3, 3))]
            let door = RoomSurface(kind: .door, transform: try transform(3, 1.0, 2.6).rotatedAboutWorldY(radians: -.pi / 2),
                                   dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0))
            let geometry = try room(walls, doors: [door], objects: [cabinet], floor: (3, 1.5, 6, 3))
            let spot = SIMD3<Float>(1.5, 0.85, -poke + 0.05)
            let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: spot, targetObjectID: cabinet.id))
            let way = try XCTUnwrap(guide.way(from: SIMD3(1.5, 1.3, 2.4)), "poke \(poke)")
            XCTAssertFalse(way.isStraightLine, "a way through the room, not the straight line kept for when there is none, poke \(poke)")
            XCTAssertEqual(crossings(way.points, geometry), 0, "poke \(poke): \(way.points)")
            XCTAssertTrue(way.points.allSatisfy { $0.x < 3 && $0.z > 0 }, "it stays in the room, poke \(poke): \(way.points)")
            XCTAssertLessThan(way.lengthMeters, 2.5)
        }
    }

    // MARK: - 3. Closing a wall end

    func testAChimneyBreastsCornersAreNeverLengthened() throws {
        // A room 5 by 4 m whose north wall steps 0.4 m into the room for a chimney breast from x 2 to 2.6.
        let walls: [(SIMD2<Float>, SIMD2<Float>)] = [(SIMD2(0, 0), SIMD2(2, 0)), (SIMD2(2, 0), SIMD2(2, 0.4)), (SIMD2(2, 0.4), SIMD2(2.6, 0.4)),
                                                     (SIMD2(2.6, 0.4), SIMD2(2.6, 0)), (SIMD2(2.6, 0), SIMD2(5, 0)), (SIMD2(5, 0), SIMD2(5, 4)),
                                                     (SIMD2(5, 4), SIMD2(0, 4)), (SIMD2(0, 4), SIMD2(0, 0))]
        let desk = try box("table", x: 4.6, z: 2, width: 0.6, depth: 1.0, height: 0.75)
        let geometry = try room(walls, objects: [desk], floor: (2.5, 2, 5, 4))
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(4.6, 0.75, 2), targetObjectID: desk.id))
        // Past the breast's front corners, 8 cm in front of them: no wall there.
        XCTAssertFalse(guide.isAWallBetween(SIMD2(1.8, 0.48), SIMD2(2.8, 0.48)))
        XCTAssertFalse(guide.isAWallBetween(SIMD2(1.9, 0.6), SIMD2(2.1, 0.45)))
        XCTAssertTrue(guide.isAWallBetween(SIMD2(1.8, 0.2), SIMD2(2.2, 0.2)), "the breast's side is a wall")
    }

    func testAGapBesideADoorIsClosedAndTheDoorStaysOpen() throws {
        // The wall between two rooms (x 3) with a door from z 1.2 to 2.0 and a 20 cm gap just beside it, z 1.0 to 1.2.
        let walls: [(SIMD2<Float>, SIMD2<Float>)] = [(SIMD2(0, 0), SIMD2(6, 0)), (SIMD2(6, 0), SIMD2(6, 3)), (SIMD2(6, 3), SIMD2(0, 3)),
                                                     (SIMD2(0, 3), SIMD2(0, 0)), (SIMD2(3, 0), SIMD2(3, 1.0)), (SIMD2(3, 1.2), SIMD2(3, 3))]
        let door = RoomSurface(kind: .door, transform: try transform(3, 1.0, 1.6).rotatedAboutWorldY(radians: -.pi / 2),
                               dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0))
        let desk = try box("table", x: 5.6, z: 1.5, width: 0.6, depth: 1.0, height: 0.75)
        let geometry = try room(walls, doors: [door], objects: [desk], floor: (3, 1.5, 6, 3))
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(5.6, 0.75, 1.5), targetObjectID: desk.id))
        XCTAssertTrue(guide.isAWallBetween(SIMD2(2.8, 1.1), SIMD2(3.2, 1.1)), "the gap beside the door is closed")
        for z: Float in [1.25, 1.6, 1.95] {
            XCTAssertFalse(guide.isAWallBetween(SIMD2(2.8, z), SIMD2(3.2, z)), "the door is open at z \(z)")
        }
    }
}
