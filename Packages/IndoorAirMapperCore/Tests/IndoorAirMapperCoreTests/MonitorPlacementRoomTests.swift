import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 132 (the owner, build 102: "It looked like the green thing was way. way off the table"): CO2 sensor spots with
/// room for error. Made-up rooms only, none of the owner's.
final class MonitorPlacementRoomTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)

    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    /// Four walls 2.5 m high round a floor at 0, x 0 to `width`, z 0 to `depth`. The floor can reach `floorOver` past
    /// the walls, as a scan's floor sometimes does.
    private func walls(width: Float = 4, depth: Float = 4.5, floorOver: Float = 0) throws -> [RoomSurface] {
        [
            RoomSurface(kind: .wall, transform: try transform(width / 2, 1.25, 0), dimensions: CodableVector3(x: width, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(width / 2, 1.25, depth), dimensions: CodableVector3(x: width, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, 1.25, depth / 2).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: depth, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(width, 1.25, depth / 2).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: depth, y: 2.5, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(width / 2, 0, depth / 2),
                        dimensions: CodableVector3(x: width + 2 * floorOver, y: depth + 2 * floorOver, z: 0)),
        ]
    }

    private func box(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float, bottom: Float = 0) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, bottom + height / 2, z),
                   dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    /// How far a point lies in from its box's nearest side, seen from above.
    private func roomInTheBox(_ point: SIMD3<Float>, _ object: RoomObject) -> Float {
        let half = simd_abs(object.dimensions.simd) / 2
        let local = object.transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
        return min(half.x - abs(local.x), half.z - abs(local.z))
    }

    // MARK: - 1. The spot within a green

    /// A table half within a metre of a bed: the green is the far part of it, cut by the rule, not by the table's edge.
    /// The green's own middle lies near the table's end. The spot is the point of the green with the most room to the
    /// table's real edges, which lies by the rule's line, and it still passes the check.
    func testTheSpotIsTheGreensDeepestPointOnTheTopNotTheGreensMiddle() throws {
        // x 1.4 to 2.6, z 1.85 to 2.65.
        let table = try box("table", x: 2.0, z: 2.25, width: 1.2, depth: 0.8, height: 0.75)
        // x 0.4 to 1.3: the table's part nearer than a metre is not green.
        let bed = try box("bed", x: 0.85, z: 2.25, width: 0.9, depth: 1.5, height: 0.6)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table, bed], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let patch = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        XCTAssertEqual(target.patchIndex, spots.patches.firstIndex(of: patch))

        // The green's middle, as the spot was before: its room on the table is what is left to the table's end.
        let xs = patch.points.map(\.x)
        let greenMiddleX = ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2
        let before = roomInTheBox(SIMD3(greenMiddleX, 0.75, 2.25), table)
        let room = roomInTheBox(target.position, table)
        XCTAssertGreaterThan(room, before + 0.05, "the spot has more room to the table's edges than the green's middle")
        // At least the most any cell of the green with room for the sensor beside the rule's line has.
        let needed = MonitorPlacementTarget.neededRoomMeters
        let ruleLine = (xs.min() ?? 0) - 0.025
        let most = patch.points.filter { $0.x - ruleLine >= needed - 1e-4 }.map { roomInTheBox($0, table) }.max() ?? 0
        XCTAssertGreaterThanOrEqual(room, most - 1e-4)
        XCTAssertEqual(MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patch) ?? 0, room, accuracy: 1e-4)
        // The whole sensor fits on the green there, and the check passes.
        XCTAssertGreaterThanOrEqual(target.roomMeters, needed - 1e-4)
        XCTAssertTrue(patch.rectangles.contains { $0.contains(target.position) })
        let check = MonitorPlacementCheck.check(position: CodableVector3(target.position), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertEqual(check.verdict, .fine)
    }

    /// A lamp standing on a desk is a real edge too: the spot keeps its room from it as from the desk's own edges.
    func testAThingStandingOnTheTopIsARealEdge() throws {
        // x 1.4 to 2.6, z 1.9 to 2.6.
        let desk = try box("table", x: 2.0, z: 2.25, width: 1.2, depth: 0.7, height: 0.75)
        // A lamp 20 cm across in the desk's middle.
        let lamp = try box("lamp", x: 2.0, z: 2.25, width: 0.2, depth: 0.2, height: 0.4, bottom: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [desk, lamp], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let patch = try XCTUnwrap(target.patchIndex.map { spots.patches[$0] })
        let room = try XCTUnwrap(MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patch))
        // Halfway between the lamp and the desk's end: 25 cm to each (the green's own middle there had 22.5 cm to
        // the lamp, as the green stops 5 cm before the desk's end).
        XCTAssertEqual(abs(target.position.x - 2.0) - 0.1, 0.25, accuracy: 0.005)
        XCTAssertEqual(roomInTheBox(target.position, desk), 0.25, accuracy: 0.005)
        XCTAssertEqual(room, 0.25, accuracy: 0.005)
    }

    /// On a turned top the room is measured along the top, not along the room's x and z.
    func testTheRoomOnATurnedTopIsMeasuredAlongTheTop() throws {
        let turned = try transform(2.0, 0.375, 2.25).rotatedAboutWorldY(radians: .pi / 6)
        let table = RoomObject(category: "table", transform: turned, dimensions: CodableVector3(x: 1.0, y: 0.75, z: 0.5))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let patch = try XCTUnwrap(spots.patches.first)
        // The table's middle, 25 cm from its long sides.
        XCTAssertEqual(simd_distance(SIMD2(target.position.x, target.position.z), SIMD2(2.0, 2.25)), 0, accuracy: 0.026)
        XCTAssertEqual(MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patch) ?? 0, 0.25, accuracy: 1e-3)
    }

    // MARK: - 2. Choosing among greens

    /// A long shelf and a table of about the same area, both as far from the room's middle: the table's green holds
    /// twice the room, so it comes first, though the shelf's green is a little larger.
    func testOfTwoGreensOfAboutOneSizeTheOneWithMoreRoomComesFirst() throws {
        // Green 1.6 by 0.2 m (0.32 m2), 15 cm to its long edges.
        let shelf = try box("storage", x: 2.0, z: 0.6, width: 1.7, depth: 0.3, height: 0.9)
        // Green 0.6 by 0.5 m (0.30 m2), 30 cm to its long edges. 1.65 m from the middle, as the shelf.
        let table = try box("table", x: 2.0, z: 3.9, width: 0.7, depth: 0.6, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [shelf, table], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.count, 2)
        let shelfPatch = try XCTUnwrap(spots.patches.first { $0.objectID == shelf.id })
        let tablePatch = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        XCTAssertGreaterThan(shelfPatch.areaSquareMeters, tablePatch.areaSquareMeters)
        XCTAssertEqual(spots.best?.objectID, table.id)
        XCTAssertEqual(MonitorPlacementTarget.targets(of: spots).map(\.objectID), [table.id, shelf.id])
    }

    /// Far apart in size, area still wins: a long counter's green is more than twice a small table's, so the counter
    /// comes first though the table has more room.
    func testAGreenUnderHalfTheLargestsSizeNeverComesFirst() throws {
        // Green 2.3 by 0.25 m (0.575 m2), 17.5 cm room.
        let counter = try box("storage", x: 2.0, z: 0.6, width: 2.4, depth: 0.35, height: 0.9)
        // Green 0.5 by 0.5 m (0.25 m2), 30 cm room, right in the middle.
        let table = try box("table", x: 2.0, z: 2.25, width: 0.6, depth: 0.6, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table, counter], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.best?.objectID, counter.id)
        XCTAssertEqual(MonitorPlacementTarget.targets(of: spots).map(\.objectID), [counter.id, table.id])
    }

    /// Two tables just alike: the one nearer the room's middle comes first, since a turn moves a far spot more. The
    /// one in the corner is first in the scan, which decided before.
    func testOfTwoGreensJustAlikeTheOneNearerTheRoomsMiddleComesFirst() throws {
        let corner = try box("table", x: 3.4, z: 0.5, width: 0.8, depth: 0.6, height: 0.75)
        let middle = try box("table", x: 2.0, z: 1.6, width: 0.8, depth: 0.6, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [corner, middle], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.count, 2)
        XCTAssertEqual(spots.patches[0].areaSquareMeters, spots.patches[1].areaSquareMeters, accuracy: 1e-9)
        XCTAssertEqual(spots.best?.objectID, middle.id)
        XCTAssertEqual(MonitorPlacementTarget.targets(of: spots).map(\.objectID), [middle.id, corner.id])
        XCTAssertEqual(spots.patches.filter(\.isBest).count, 1)
    }

    func testTheRoomsMiddleIsTheMiddleOfItsWalls() throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [], capturedAt: date)
        let middle = try XCTUnwrap(MonitorPlacementRoom.middle(of: geometry))
        XCTAssertEqual(middle.x, 2.0, accuracy: 1e-4)
        XCTAssertEqual(middle.y, 2.25, accuracy: 1e-4)
        XCTAssertNil(MonitorPlacementRoom.middle(of: RoomGeometry(source: .fixture, surfaces: [], objects: [], capturedAt: date)))
    }

    func testTheOrderRule() {
        // Close in size: the most room after the turn; within a centimetre, the larger.
        XCTAssertEqual(MonitorPlacementRoom.order([(0.30, 0.10), (0.32, 0.05)]), [0, 1])
        XCTAssertEqual(MonitorPlacementRoom.order([(0.30, 0.10), (0.32, 0.095)]), [1, 0])
        // Under half the largest: area first.
        XCTAssertEqual(MonitorPlacementRoom.order([(0.10, 0.30), (0.32, 0.05)]), [1, 0])
        // Equal in all: the first.
        XCTAssertEqual(MonitorPlacementRoom.order([(0.2, 0.1), (0.2, 0.1)]), [0, 1])
        // Each step picks among what is left.
        // The largest left decides what is close: after the 0.6, the 1.0 leaves the 0.4 out.
        XCTAssertEqual(MonitorPlacementRoom.order([(1.0, 0.0), (0.6, 0.2), (0.4, 0.3)]), [1, 0, 2])
        XCTAssertEqual(MonitorPlacementRoom.order([]), [])
    }

    func testTheTurnTakesTheDistanceFromTheMiddleTimesTheTangentOfTwoDegrees() {
        let room = MonitorPlacementRoom.roomAfterABadTurn(roomMeters: 0.2, at: SIMD3(3, 0.8, 0), middle: SIMD2(0, 0))
        XCTAssertEqual(room, 0.2 - 3 * tan(2 * .pi / 180), accuracy: 1e-5)
        XCTAssertEqual(MonitorPlacementRoom.roomAfterABadTurn(roomMeters: 0.2, at: SIMD3(3, 0.8, 0), middle: nil), 0.2)
    }

    // MARK: - 3. The marked spot

    /// A nightstand by the bed, so no green: the marked spot is the middle of its own square, so the sensor has room on
    /// every side, and the square stays 5 cm in from the top's edge.
    func testTheMarkedSpotIsTheMiddleOfItsSquare() throws {
        let bed = try box("bed", x: 2.0, z: 3.5, width: 1.6, depth: 2.0, height: 0.6)
        // x 0.675 to 1.125, z 4.05 to 4.45.
        let nightstand = try box("table", x: 0.9, z: 4.25, width: 0.45, depth: 0.4, height: 0.55)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [bed, nightstand], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let marked = try XCTUnwrap(spots.fallback)
        let square = marked.rectangle
        XCTAssertEqual(marked.position.x, square.transform.position.x, accuracy: 1e-4)
        XCTAssertEqual(marked.position.z, square.transform.position.z, accuracy: 1e-4)
        let margin = MonitorPlacementSpots.edgeMarginMeters
        XCTAssertGreaterThanOrEqual(square.transform.position.x - square.width / 2, 0.675 + margin - 1e-4)
        XCTAssertLessThanOrEqual(square.transform.position.x + square.width / 2, 1.125 - margin + 1e-4)
        XCTAssertGreaterThanOrEqual(square.transform.position.z - square.depth / 2, 4.05 + margin - 1e-4)
        XCTAssertLessThanOrEqual(square.transform.position.z + square.depth / 2, 4.45 - margin + 1e-4)
        // Room on every side of the sensor: half the square plus the 5 cm.
        XCTAssertGreaterThanOrEqual(roomInTheBox(marked.position, nightstand), min(square.width, square.depth) / 2 + margin - 1e-4)
        // What it breaks is judged where it is.
        let check = MonitorPlacementCheck.check(position: CodableVector3(marked.position), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertEqual(marked.check, check)
        // The guide leads to that same point.
        XCTAssertEqual(MonitorPlacementTarget.targets(of: spots).first?.position, marked.position)
    }

    // MARK: - 4. Floor spots

    /// A small washroom with no tops (after task 128's review of a frozen room, made up here): a sink hung on the wall
    /// in the back corner with a 2 cm gap behind it, a toilet, and a door in the front wall. The scan's floor reaches
    /// 4 cm past the walls. The floor spot is never in the gap behind the sink, 1 cm from two walls: the whole sensor
    /// fits where it is, and the guide's free floor is within arm's reach.
    func testAFloorSpotFitsTheSensorAndCanBeReached() throws {
        var surfaces = try walls(width: 1.2, depth: 2.0, floorOver: 0.04)
        surfaces.append(RoomSurface(kind: .door, transform: try transform(0.9, 1.0, 0), dimensions: CodableVector3(x: 0.6, y: 2.0, z: 0.05)))
        // x 0 to 0.5, z 1.42 to 1.98, hung 0.75 m up.
        let sink = try box("sink", x: 0.25, z: 1.70, width: 0.5, depth: 0.56, height: 0.2, bottom: 0.75)
        // x 0.7 to 1.1, z 1.3 to 2.0.
        let toilet = try box("toilet", x: 0.9, z: 1.65, width: 0.4, depth: 0.7, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [sink, toilet], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let marked = try XCTUnwrap(spots.fallback)
        XCTAssertNil(marked.objectID)
        let flat = SIMD2(marked.position.x, marked.position.z)
        let pieces = SensorSpotGuide.wallPieces(in: geometry)
        let margin = MonitorPlacementSpots.edgeMarginMeters
        XCTAssertGreaterThanOrEqual(pieces.map { SensorSpotGuide.distance(flat, toSegment: $0) }.min() ?? 0, margin - 1e-4, "clear of the walls")
        for footprint in SensorSpotGuide.footprints(in: geometry, floorY: 0) {
            XCTAssertGreaterThanOrEqual(footprint.distance(to: flat), margin - 1e-4, "clear of the sink and the toilet")
        }
        // The route reaches it: from the door, it ends within arm's reach of the spot.
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: marked.position))
        let way = try XCTUnwrap(guide.way(from: SIMD3(0.9, 1.3, 0.3)))
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), flat), SensorSpotGuideConstants.reachMeters + 1e-3)
        XCTAssertFalse(way.isStraightLine)
    }

    /// Task 132, second part: a bare room, so every floor point breaks only the height rule. The floor spot keeps 30 cm
    /// from the walls (not the first corner of the floor, 5 cm from two walls) and stops there: it doesn't walk to the
    /// middle of the room.
    func testAFloorSpotKeepsThirtyCentimetresFromTheWallsAndNoMore() throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(width: 3, depth: 3), objects: [], capturedAt: date)
        let marked = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertNil(marked.objectID)
        let flat = SIMD2(marked.position.x, marked.position.z)
        let wall = SensorSpotGuide.wallPieces(in: geometry).map { SensorSpotGuide.distance(flat, toSegment: $0) }.min() ?? 0
        XCTAssertGreaterThanOrEqual(wall, MonitorPlacementRoom.floorClearanceMeters - 1e-4)
        XCTAssertLessThan(wall, MonitorPlacementRoom.floorClearanceMeters + 0.1, "not walked into the middle")
    }

    /// The washroom again: of its qualifying floor points, the spot has the most room there is, so never a corner 5 cm
    /// from two walls when a point with more room is there.
    func testTheWashroomsFloorSpotHasTheMostRoomItsFloorOffers() throws {
        var surfaces = try walls(width: 1.2, depth: 2.0, floorOver: 0.04)
        surfaces.append(RoomSurface(kind: .door, transform: try transform(0.9, 1.0, 0), dimensions: CodableVector3(x: 0.6, y: 2.0, z: 0.05)))
        let sink = try box("sink", x: 0.25, z: 1.70, width: 0.5, depth: 0.56, height: 0.2, bottom: 0.75)
        let toilet = try box("toilet", x: 0.9, z: 1.65, width: 0.4, depth: 0.7, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [sink, toilet], capturedAt: date)
        let marked = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        let floor = try XCTUnwrap(MonitorPlacementRoom.Floor(geometry))
        let capped = { (point: SIMD3<Float>) in min(floor.clearance(at: point), MonitorPlacementRoom.floorClearanceMeters) }
        let most = MonitorPlacementSpots.floorPoints(in: geometry).map(\.point)
            .filter { floor.sensorFits(at: $0) && floor.isWithinReach($0) }.map(capped).max() ?? 0
        XCTAssertGreaterThan(most, 0.2)
        XCTAssertEqual(capped(marked.position), most, accuracy: MonitorPlacementRoom.sameRoomMeters + 1e-4)
    }

    func testTheFloorRule() {
        // Fewest rules first.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(2, 0.1, 0.30), (1, 0.5, 0.05)]), 1)
        // Then the most room up to 30 cm, then the least shortfall.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.05), (1, 0.7, 0.25)]), 1)
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.7, 0.45), (1, 0.6, 0.31)]), 1)
        // Within a centimetre of room is the same room.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.7, 0.25), (1, 0.6, 0.245)]), 1)
        // All alike: the first.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.4), (1, 0.5, 0.4)]), 0)
        XCTAssertNil(MonitorPlacementRoom.floorPick([]))
    }

    /// A closet too small for anyone to stand in by the guide's limits: no spot on its floor at all, so the guide says
    /// the iPad can't find a best spot.
    func testAFloorNoOneCanReachGetsNoSpot() throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(width: 0.35, depth: 0.35), objects: [], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertNil(spots.fallback)
        XCTAssertTrue(MonitorPlacementTarget.targets(of: spots).isEmpty)
    }
}
