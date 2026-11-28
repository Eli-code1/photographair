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
    private func walls(width: Float = 4, depth: Float = 4.5, floorOver: Float = 0, x0: Float = 0, z0: Float = 0) throws -> [RoomSurface] {
        [
            RoomSurface(kind: .wall, transform: try transform(x0 + width / 2, 1.25, z0), dimensions: CodableVector3(x: width, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(x0 + width / 2, 1.25, z0 + depth), dimensions: CodableVector3(x: width, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(x0, 1.25, z0 + depth / 2).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: depth, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(x0 + width, 1.25, z0 + depth / 2).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: depth, y: 2.5, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(x0 + width / 2, 0, z0 + depth / 2),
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

    /// Review 1, M5 (the reviewer's probe P2): a counter turned 30 degrees with a sink set into its right part. The real
    /// edges turn with the counter and include the sink: the spot is left of the sink, never nearer it than its room.
    func testASinkInATurnedCounterIsARealEdge() throws {
        let turn: Float = .pi / 6
        let counter = RoomObject(category: "counter", transform: try transform(2.0, 0.45, 2.25).rotatedAboutWorldY(radians: turn),
                                 dimensions: CodableVector3(x: 1.6, y: 0.9, z: 0.6))
        // The sink at the counter's local x 0.3, flush with its top, turned with it (local x maps to cos, 0, -sin).
        let sinkCenter = SIMD3<Float>(2.0 + 0.3 * cos(turn), 0.8, 2.25 - 0.3 * sin(turn))
        let sink = RoomObject(category: "sink", transform: try transform(sinkCenter.x, sinkCenter.y, sinkCenter.z).rotatedAboutWorldY(radians: turn),
                              dimensions: CodableVector3(x: 0.5, y: 0.2, z: 0.4))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [counter, sink], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let patch = try XCTUnwrap(target.patchIndex.map { spots.patches[$0] })
        let local = counter.transform.simdMatrix.inverse * SIMD4<Float>(target.position, 1)
        let room = try XCTUnwrap(MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patch))
        let sinkLocal = sink.transform.simdMatrix.inverse * SIMD4<Float>(target.position, 1)
        let toSink = max(abs(sinkLocal.x) - 0.25, abs(sinkLocal.z) - 0.2)
        XCTAssertLessThanOrEqual(room, toSink + 0.03)
        XCTAssertLessThan(local.x, 0.04)
        // Halfway between the counter's left end and the sink: 30 cm to its long sides, the most there is.
        XCTAssertEqual(room, 0.3, accuracy: 0.005)
    }

    /// Review 1, M2: room to the top's edges counts up to 30 cm, then room on the green decides. A big table half within a
    /// metre of a bed: its green begins at the rule's line, where the table's own room is largest. The spot keeps its
    /// 30 cm to the table's edges and moves into the green, not onto the rule's line 5 cm from it.
    func testRoomToTheTopsEdgesCountsUpToThirtyCentimetres() throws {
        // x 1.2 to 2.8, z 1.45 to 3.05.
        let table = try box("table", x: 2.0, z: 2.25, width: 1.6, depth: 1.6, height: 0.75)
        // x 0 to 1.1: the green begins about 2.1.
        let bed = try box("bed", x: 0.55, z: 2.25, width: 1.1, depth: 2.0, height: 0.6)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table, bed], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let patch = try XCTUnwrap(target.patchIndex.map { spots.patches[$0] })
        XCTAssertGreaterThanOrEqual(MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patch) ?? 0, MonitorPlacementRoom.topRoomCapMeters - 1e-3)
        XCTAssertGreaterThanOrEqual(target.roomMeters, 0.25, "well inside the green, not by the rule's line")
    }

    /// Review 1, M3: a counter whose box reaches 10 cm through its wall. The real top ends at the wall, so the room to
    /// the edges is measured to the wall, not to the box's far side.
    func testATopEndsAtItsWall() throws {
        // x 1.5 to 2.5, z 4.0 to 4.6, the wall at z 4.5.
        let counter = try box("storage", x: 2.0, z: 4.3, width: 1.0, depth: 0.6, height: 0.9)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [counter], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: spots).first)
        let patch = try XCTUnwrap(target.patchIndex.map { spots.patches[$0] })
        let room = try XCTUnwrap(MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patch))
        XCTAssertEqual(room, min(target.position.z - 4.0, 4.5 - target.position.z), accuracy: 1e-3)
        XCTAssertEqual(target.position.z, 4.25, accuracy: 0.026)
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

    /// Review 1, M1: the turn is taken about the worse of two places, the room's middle and where the scan began (the
    /// scan's origin, which "Position accuracy" measures from). Two tables just alike in a long room: one 0.5 m past the
    /// middle but 4 m from the scan's start, one 1.5 m before the middle and 2 m from the start. The second comes first.
    func testTheTurnIsTakenAboutTheWorseOfTheMiddleAndTheScansStart() throws {
        // A room 8 m by 2 m from x -0.5 to 7.5: its middle at x 3.5, the scan's start at x 0.
        let far = try box("table", x: 4.0, z: 0, width: 0.8, depth: 0.6, height: 0.75)
        let near = try box("table", x: 2.0, z: 0, width: 0.8, depth: 0.6, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(width: 8, depth: 2, x0: -0.5, z0: -1), objects: [far, near], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.count, 2)
        XCTAssertEqual(spots.best?.objectID, near.id)
        XCTAssertEqual(MonitorPlacementTarget.targets(of: spots).map(\.objectID), [near.id, far.id])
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

    func testTheTurnTakesTheDistanceFromTheWorsePivotTimesTheTangentOfTwoDegrees() {
        let point = SIMD3<Float>(3, 0.8, 0)
        XCTAssertEqual(MonitorPlacementRoom.roomAfterABadTurn(roomMeters: 0.2, at: point, pivots: [SIMD2(2.5, 0), SIMD2(0, 0)]),
                       0.2 - 3 * tan(2 * .pi / 180), accuracy: 1e-5)
        XCTAssertEqual(MonitorPlacementRoom.roomAfterABadTurn(roomMeters: 0.2, at: point, pivots: [SIMD2(0, 0), SIMD2(2.5, 0)]),
                       0.2 - 3 * tan(2 * .pi / 180), accuracy: 1e-5)
        XCTAssertEqual(MonitorPlacementRoom.roomAfterABadTurn(roomMeters: 0.2, at: point, pivots: []), 0.2)
    }

    // MARK: - 3. The marked spot

    /// A nightstand by the bed, so no green. Review 2, m1: the marked spot is placed as a floor spot is chosen. Its point
    /// (5 cm in from the edge farthest from the bed), the point 10 cm in, and its square's middle all break the bed
    /// rule; the sensor gets its 10 cm of room first, then the place farthest from the bed wins: 10 cm in, not the
    /// middle 15 cm in, which is 5 cm nearer the bed. The square stays 5 cm in from the top's edge.
    func testTheMarkedSpotKeepsTenCentimetresThenStaysFarthestFromWhatItBreaks() throws {
        let bed = try box("bed", x: 2.0, z: 3.5, width: 1.6, depth: 2.0, height: 0.6)
        // x 0.675 to 1.125, z 4.05 to 4.45.
        let nightstand = try box("table", x: 0.9, z: 4.25, width: 0.45, depth: 0.4, height: 0.55)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [bed, nightstand], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let marked = try XCTUnwrap(spots.fallback)
        let square = marked.rectangle
        XCTAssertEqual(marked.position.x, 0.675 + MonitorPlacementRoom.floorNearClearanceMeters, accuracy: 1e-3)
        XCTAssertTrue(square.contains(marked.position))
        let margin = MonitorPlacementSpots.edgeMarginMeters
        XCTAssertGreaterThanOrEqual(square.transform.position.x - square.width / 2, 0.675 + margin - 1e-4)
        XCTAssertLessThanOrEqual(square.transform.position.x + square.width / 2, 1.125 - margin + 1e-4)
        XCTAssertGreaterThanOrEqual(square.transform.position.z - square.depth / 2, 4.05 + margin - 1e-4)
        XCTAssertLessThanOrEqual(square.transform.position.z + square.depth / 2, 4.45 - margin + 1e-4)
        // 10 cm of room on every side of the sensor's middle.
        XCTAssertGreaterThanOrEqual(roomInTheBox(marked.position, nightstand), MonitorPlacementRoom.floorNearClearanceMeters - 1e-4)
        // What it breaks is judged where it is, and it is no nearer the bed than the square's middle.
        let check = MonitorPlacementCheck.check(position: CodableVector3(marked.position), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertEqual(marked.check, check)
        let middle = MonitorPlacementCheck.check(position: CodableVector3(square.transform.position), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertGreaterThan(check.nearestSeatOrBedMeters ?? 0, (middle.nearestSeatOrBedMeters ?? 0) + 0.04)
        // The guide leads to that same point.
        XCTAssertEqual(MonitorPlacementTarget.targets(of: spots).first?.position, marked.position)
    }

    /// Review 4, I2 (Room H's shape, made up): an 84 by 55 cm counter against the wall with a sink set into it, and a
    /// toilet beside it as the room's only seat, so all of the counter is within a metre of the toilet and none is
    /// green. The part farthest from the toilet is a 10 cm strip between the sink and the counter's end, where the
    /// sensor would have 5 cm of room. The marked spot is chosen as a floor spot is: 10 cm of room before distance from
    /// the toilet, so it lies on the other side of the sink with room on every side.
    func testAMarkedSpotBySinkAndToiletKeepsItsRoom() throws {
        // x 1.0 to 1.84, z 0 to 0.55, 0.8 m up.
        let counter = try box("storage", x: 1.42, z: 0.275, width: 0.84, depth: 0.55, height: 0.8)
        // x 1.24 to 1.74, z 0.1 to 0.45, flush with the counter.
        let sink = try box("sink", x: 1.49, z: 0.275, width: 0.5, depth: 0.35, height: 0.2, bottom: 0.6)
        // x 0.5 to 0.9, z 0 to 0.7.
        let toilet = try box("toilet", x: 0.7, z: 0.35, width: 0.4, depth: 0.7, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(width: 2.5, depth: 2.5), objects: [counter, sink, toilet], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let marked = try XCTUnwrap(spots.fallback)
        XCTAssertEqual(marked.objectID, counter.id)
        XCTAssertEqual(marked.check.verdict, .advice([.fartherFromSeatOrBed]))
        let flat = SIMD2(marked.position.x, marked.position.z)
        let toTheSink = try XCTUnwrap(SensorSpotGuide.footprint(of: sink)).distance(to: flat)
        XCTAssertGreaterThanOrEqual(roomInTheBox(marked.position, counter), MonitorPlacementRoom.floorNearClearanceMeters - 1e-3, "away from the edge")
        XCTAssertGreaterThanOrEqual(toTheSink, MonitorPlacementRoom.floorNearClearanceMeters - 1e-3, "away from the sink")
        XCTAssertLessThan(marked.position.x, 1.24, "the side of the sink with room")
    }

    /// Review 1, I1 (the reviewer's probe P1): only a thin strip at a table's far end is a metre from the bed, too thin
    /// for a green, so the room gets a marked spot. Its square's middle would lie within a metre of the bed, while the
    /// point 5 cm in from the table's end breaks no rule: the spot stays there.
    func testTheMarkedSpotKeepsItsPointWhenTheMiddleWouldBreakARule() throws {
        let bed = try box("bed", x: 0.5, z: 2.25, width: 0.8, depth: 2.0, height: 0.6)
        // x 1.4 to 1.98.
        let table = try box("table", x: 1.69, z: 2.25, width: 0.58, depth: 0.5, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [bed, table], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let marked = try XCTUnwrap(spots.fallback)
        XCTAssertEqual(marked.check.verdict, .fine)
        XCTAssertEqual(marked.check, MonitorPlacementCheck.check(position: CodableVector3(marked.position), statedHeightMeters: nil, geometry: geometry, vents: []))
        XCTAssertTrue(marked.rectangle.contains(marked.position))
        XCTAssertGreaterThanOrEqual(roomInTheBox(marked.position, table), MonitorPlacementSpots.edgeMarginMeters - 1e-4, "the whole sensor on the table")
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
        // Review 1, I2: the route reaches it from every place a person can stand in the room (the guide's free floor,
        // every 10 cm): it ends within arm's reach of the spot, or the person already is there.
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: marked.position))
        let footprints = SensorSpotGuide.footprints(in: geometry, floorY: 0)
        var starts = 0
        for x in stride(from: Float(0.05), to: 1.2, by: 0.1) {
            for z in stride(from: Float(0.05), to: 2.0, by: 0.1) {
                let feet = SIMD2(x, z)
                guard pieces.allSatisfy({ SensorSpotGuide.distance(feet, toSegment: $0) >= SensorSpotGuideConstants.wallClearanceMeters }),
                      footprints.allSatisfy({ $0.distance(to: feet) >= SensorSpotGuideConstants.tightFurnitureClearanceMeters }) else { continue }
                starts += 1
                let person = SIMD3(x, 1.3, z)
                guard let way = guide.way(from: person) else {
                    XCTAssertTrue(guide.isWithinReach(person), "no way from (\(x), \(z)) and not within reach")
                    continue
                }
                let end = try XCTUnwrap(way.points.last)
                XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), flat), SensorSpotGuideConstants.reachMeters + 1e-3, "from (\(x), \(z))")
                XCTAssertFalse(way.isStraightLine)
            }
        }
        XCTAssertGreaterThan(starts, 10)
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

    /// The washroom again: its spot keeps at least 10 cm from the walls and the fixtures (review 1, I3: room up to 10 cm
    /// comes before the distance from what it breaks), so never a corner 5 cm from two walls.
    func testTheWashroomsFloorSpotKeepsTenCentimetresFromWallsAndFixtures() throws {
        var surfaces = try walls(width: 1.2, depth: 2.0, floorOver: 0.04)
        surfaces.append(RoomSurface(kind: .door, transform: try transform(0.9, 1.0, 0), dimensions: CodableVector3(x: 0.6, y: 2.0, z: 0.05)))
        let sink = try box("sink", x: 0.25, z: 1.70, width: 0.5, depth: 0.56, height: 0.2, bottom: 0.75)
        let toilet = try box("toilet", x: 0.9, z: 1.65, width: 0.4, depth: 0.7, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [sink, toilet], capturedAt: date)
        let marked = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        let floor = try XCTUnwrap(MonitorPlacementRoom.Floor(geometry))
        XCTAssertGreaterThanOrEqual(floor.clearance(at: marked.position), MonitorPlacementRoom.floorNearClearanceMeters - 1e-4)
    }

    /// Review 1, I2 (the reviewer's probe P3): two tall cabinets close off a corner of a room with no tops. The pocket's
    /// middle has floor of its own, but no route from the door enters it, so the floor spot is never there.
    func testAFloorSpotIsNeverInAPocketTheRouteCantEnter() throws {
        let one = try box("refrigerator", x: 1.0, z: 3.9, width: 0.4, depth: 1.2, height: 1.8)
        let two = try box("refrigerator", x: 0.6, z: 3.5, width: 1.2, depth: 0.4, height: 1.8)
        var surfaces = try walls()
        surfaces.append(RoomSurface(kind: .door, transform: try transform(3.0, 1.0, 0), dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0.05)))
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [one, two], capturedAt: date)
        let marked = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertFalse(marked.position.x < 0.8 && marked.position.z > 3.7, "in the pocket")
        // Review 3: the guide's own free floor splits into the pocket and the rest.
        let guide0 = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(2, 0, 2.25)))
        XCTAssertGreaterThanOrEqual(guide0.freeFloor().sizes.count, 2)
        // From the door the route ends within arm's reach.
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: marked.position))
        let way = try XCTUnwrap(guide.way(from: SIMD3(3.0, 1.3, 0.3)))
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), SIMD2(marked.position.x, marked.position.z)), SensorSpotGuideConstants.reachMeters + 1e-3)
    }

    /// Review 1, I3 (the coordinator's order): fewest rules broken; room up to 10 cm; the least shortfall (the farthest
    /// from what it breaks); room up to 30 cm; the first. Differences under a centimetre don't count.
    func testTheFloorRule() {
        // Fewest rules first.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(2, 0.1, 0.30), (1, 0.5, 0.05)]), 1)
        // Room up to 10 cm before the shortfall.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.2, 0.05), (1, 0.7, 0.10)]), 1)
        // Past 10 cm, the shortfall before more room.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.30), (1, 0.4, 0.12)]), 1)
        // Shortfalls alike within a centimetre: room up to 30 cm.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.12), (1, 0.505, 0.30)]), 1)
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.45), (1, 0.5, 0.31)]), 0)
        // Within a centimetre of room is the same room.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.25), (1, 0.5, 0.245)]), 0)
        // All alike: the first.
        XCTAssertEqual(MonitorPlacementRoom.floorPick([(1, 0.5, 0.4), (1, 0.5, 0.4)]), 0)
        XCTAssertNil(MonitorPlacementRoom.floorPick([]))
    }

    private func door(x: Float) throws -> RoomSurface {
        RoomSurface(kind: .door, transform: try transform(x, 1.0, 0), dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0.05))
    }

    /// Review 2, N1 (the reviewer's probe P6): a 12 by 12 m room with no tops, three doors in its front wall, and a row
    /// of tall wardrobes right across it. The back half ranks first (farther from the doors) but no route reaches it.
    /// The spot is in the front half, found at once: one fill of the free floor, not a guide per point.
    ///
    /// Task 143: the work is counted, not timed. The 1 s limit took 0.79 s alone and 2.5 s on a Mac Studio busy with
    /// other tests side by side. What it guards is the count: one guide and one fill for the room, and a guide for each
    /// of at most `floorConfirmTries` points, where a guide per point (the build before review 2) made hundreds.
    func testACutOffBackHalfGivesASpotInTheFrontHalfQuickly() throws {
        var surfaces = try walls(width: 12, depth: 12)
        surfaces += [try door(x: 2), try door(x: 6), try door(x: 10)]
        // z 6.0 to 6.6, wall to wall.
        let row = try (0..<6).map { try box("wardrobe", x: 1 + 2 * Float($0), z: 6.3, width: 2, depth: 0.6, height: 2.0) }
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: row, capturedAt: date)
        let work = MonitorPlacementRoom.FloorWork()
        let started = ProcessInfo.processInfo.systemUptime
        let spots = MonitorPlacementRoom.$floorWork.withValue(work) { MonitorPlacementSpots.find(geometry: geometry, vents: []) }
        let seconds = ProcessInfo.processInfo.systemUptime - started
        print(String(format: "task 132 review 2: the wardrobe room took %.2f s, %d guides, %d fills", seconds, work.guides, work.fills))
        let marked = try XCTUnwrap(spots.fallback)
        XCTAssertLessThan(marked.position.z, 6.0, "in the front half")
        XCTAssertTrue(marked.isConfirmedByTheGuide)
        XCTAssertEqual(work.fills, 1, "one fill of the free floor for the room")
        XCTAssertGreaterThanOrEqual(work.guides, 2, "the room's guide and at least one confirmation")
        XCTAssertLessThanOrEqual(work.guides, 1 + MonitorPlacementRoom.floorConfirmTries, "never a guide per floor point")
        // Only a disaster: the counts above are the measure (as in `testLargeRoomIsFast`).
        XCTAssertLessThan(seconds, 60)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: marked.position))
        let way = try XCTUnwrap(guide.way(from: SIMD3(6, 1.3, 0.3)))
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), SIMD2(marked.position.x, marked.position.z)), SensorSpotGuideConstants.reachMeters + 1e-3)
    }

    /// Review 2, N2 (the reviewer's probe P8): an L shaped hall with no door scanned and no tops. Its walls' middle lies
    /// in the notch outside the L, so the largest free floor inside the walls stands in for the entrance.
    func testAnLShapedHallWithNoDoorGetsAFloorSpot() throws {
        func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) throws -> RoomSurface {
            let middle = (a + b) / 2, along = b - a
            let placed = try SpatialTransform(translation: SIMD3(middle.x, 1.25, middle.y)).rotatedAboutWorldY(radians: atan2(-along.y, along.x))
            return RoomSurface(kind: .wall, transform: placed, dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
        }
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 1.2), SIMD2(1.2, 1.2), SIMD2(1.2, 4), SIMD2(0, 4)]
        let geometry = RoomGeometry(source: .fixture, surfaces: try corners.indices.map { try wall(corners[$0], corners[($0 + 1) % corners.count]) },
                                    objects: [], capturedAt: date)
        let middle = try XCTUnwrap(MonitorPlacementRoom.middle(of: geometry))
        XCTAssertFalse(AirflowWallOutline(walls: geometry.surfaces).contains(SIMD3(middle.x, 0, middle.y)), "the walls' middle is outside the L")
        let marked = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertTrue(AirflowWallOutline(walls: geometry.surfaces).contains(marked.position))
    }

    /// Review 2, m2: a part of the room more than a metre across, cut off by cabinets, with a door of its own from the
    /// next room. Its points rank as high as the main room's, but the spot is reached from the room's main part, the
    /// free floor most of the room belongs to.
    func testACutOffPartWithItsOwnDoorIsNotTheSpot() throws {
        // x 1.6 to 2.0, z 2.7 to 4.5, and x 0 to 1.6, z 2.7 to 3.1: the part x 0 to 1.6, z 3.1 to 4.5 is cut off.
        let one = try box("refrigerator", x: 1.8, z: 3.6, width: 0.4, depth: 1.8, height: 1.8)
        let two = try box("refrigerator", x: 0.8, z: 2.9, width: 1.6, depth: 0.4, height: 1.8)
        var surfaces = try walls()
        surfaces.append(try door(x: 3.0))
        surfaces.append(RoomSurface(kind: .door, transform: try transform(0, 1.0, 3.8).rotatedAboutWorldY(radians: .pi / 2),
                                    dimensions: CodableVector3(x: 0.7, y: 2.0, z: 0.05)))
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [one, two], capturedAt: date)
        let marked = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertFalse(marked.position.x < 1.6 && marked.position.z > 3.1, "in the cut off part")
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: marked.position))
        let way = try XCTUnwrap(guide.way(from: SIMD3(3.0, 1.3, 0.3)))
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(simd_distance(SIMD2(end.x, end.z), SIMD2(marked.position.x, marked.position.z)), SensorSpotGuideConstants.reachMeters + 1e-3)
    }

    /// Review 2, N1: the Room Scanned screen only asks whether there is green, so a room with no tops gets no floor
    /// search there; and a cancelled search stops with no spots.
    func testGreenOnlyLeavesTheFloorOutAndACancelledSearchStops() async throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(width: 3, depth: 3), objects: [], capturedAt: date)
        XCTAssertNotNil(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertNil(MonitorPlacementSpots.find(geometry: geometry, vents: [], searchesTheFloor: false).fallback)
        XCTAssertFalse(CO2ScanEndOffer.hasGreenSpot(geometry: geometry, vents: []))
        let table = try box("table", x: 1.5, z: 1.5, width: 1.0, depth: 0.6, height: 0.75)
        let furnished = RoomGeometry(source: .fixture, surfaces: try walls(width: 3, depth: 3), objects: [table], capturedAt: date)
        XCTAssertTrue(CO2ScanEndOffer.hasGreenSpot(geometry: furnished, vents: []))
        let search = Task.detached { () -> MonitorPlacementSpots in
            withUnsafeCurrentTask { $0?.cancel() }
            return MonitorPlacementSpots.find(geometry: furnished, vents: [])
        }
        let cancelled = await search.value
        XCTAssertTrue(cancelled.patches.isEmpty)
        XCTAssertNil(cancelled.fallback)
    }

    /// Before review 3: a floor spot needs room for a person to stand. A scan that caught one wall and a 20 cm strip of
    /// floor (as the self test's rooms do) gets no floor spot, so the guide says it can't find a best spot.
    func testAFloorWithNoRoomToStandGetsNoSpot() throws {
        var flat = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        flat.columns.3 = SIMD4<Float>(0.5, 0, 0.1, 1)
        let strip = RoomGeometry(source: .fixture, surfaces: [
            RoomSurface(kind: .wall, transform: try transform(0.5, 0.15, 0), dimensions: CodableVector3(x: 0.4, y: 0.3, z: 0)),
            RoomSurface(kind: .floor, transform: try SpatialTransform(validating: flat), dimensions: CodableVector3(x: 0.6, y: 0.2, z: 0)),
        ], objects: [], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: strip, vents: [])
        XCTAssertNil(spots.fallback, "a 20 cm strip of floor")
        XCTAssertTrue(MonitorPlacementTarget.targets(of: spots).isEmpty)
        XCTAssertEqual(MonitorPlacementRoom.standingRoomMeters, 0.4)
    }

    /// Review 3, I1 (the reviewer's probe P9): small rooms a person stands in every day all get a floor spot, whether
    /// the scan drew the floor flush with the walls, 4 cm past them or 5 cm short: halls from 50 to 80 cm wide, and
    /// toilet rooms 80 cm wide with 45 to 55 cm in front of a 40 by 70 cm toilet, and a larger one.
    func testHallsAndCompactToiletRoomsGetAFloorSpot() throws {
        for floorOver: Float in [0, 0.04, -0.05] {
            for width: Float in [0.5, 0.55, 0.6, 0.65, 0.7, 0.8] {
                var surfaces = try walls(width: 3, depth: width, floorOver: floorOver)
                surfaces.append(RoomSurface(kind: .door, transform: try transform(0, 1.0, width / 2).rotatedAboutWorldY(radians: .pi / 2),
                                            dimensions: CodableVector3(x: min(0.4, width - 0.1), y: 2.0, z: 0.05)))
                let hall = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [], capturedAt: date)
                XCTAssertNotNil(MonitorPlacementSpots.find(geometry: hall, vents: []).fallback, "a hall \(width) m wide, floor \(floorOver) past")
            }
            for (width, front) in [(Float(0.8), Float(0.45)), (0.8, 0.5), (0.8, 0.55), (0.9, 0.6)] {
                let depth = front + 0.7
                var surfaces = try walls(width: width, depth: depth, floorOver: floorOver)
                surfaces.append(RoomSurface(kind: .door, transform: try transform(width / 2, 1.0, 0), dimensions: CodableVector3(x: 0.6, y: 2.0, z: 0.05)))
                let toilet = try box("toilet", x: width / 2, z: depth - 0.35, width: 0.4, depth: 0.7, height: 0.75)
                let room = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [toilet], capturedAt: date)
                let marked = MonitorPlacementSpots.find(geometry: room, vents: []).fallback
                XCTAssertNotNil(marked, "a toilet room \(width) by \(depth) m, floor \(floorOver) past")
            }
        }
    }

    /// Review 3, m5: a person sits on a toilet, so the placement check keeps the sensor a metre from it as from a chair,
    /// and the aim's line names it. The sampler guidance's seats are unchanged. Review 4, I1: for where the sensor goes
    /// only. A sensor 0.8 m from a toilet is not "near people" for the fresh air estimate, and the saved seat distance
    /// still counts sofas, chairs and beds only, so the estimate and the export don't change.
    func testAToiletIsASeatForTheSensor() throws {
        let toilet = try box("toilet", x: 2.0, z: 4.15, width: 0.4, depth: 0.7, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [toilet], capturedAt: date)
        let near = MonitorPlacementCheck.check(position: CodableVector3(x: 2.0, y: 0.8, z: 3.3), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertEqual(near.verdict, .advice([.fartherFromSeatOrBed]))
        XCTAssertEqual(near.nearestSeatMeters ?? 0, 0.5, accuracy: 0.06)
        let washroom = MonitorPlacementCheck.check(position: CodableVector3(x: 2.0, y: 0.8, z: 3.0), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertEqual(washroom.nearestSeatMeters ?? 0, 0.8, accuracy: 0.01)
        XCTAssertEqual(washroom.verdict, .advice([.fartherFromSeatOrBed]))
        XCTAssertFalse(washroom.monitorNearPeople, "the fresh air estimate's seats are unchanged")
        XCTAssertNil(washroom.nearestSeatOrBedMeters, "the saved seat distance counts sofas, chairs and beds")
        let saved = String(decoding: try JSONEncoder().encode(washroom), as: UTF8.self)
        XCTAssertFalse(saved.contains("nearestSeatMeters"), "nothing new is saved")
        let read = try JSONDecoder().decode(MonitorPlacementCheck.self, from: Data(saved.utf8))
        XCTAssertFalse(read.monitorNearPeople)
        XCTAssertNil(read.nearestSeatMeters)
        // Review 5, m2: saved and read back, the check equals itself and hashes the same.
        XCTAssertEqual(read, washroom)
        XCTAssertEqual(read.hashValue, washroom.hashValue)
        XCTAssertEqual(Set([read, washroom]).count, 1)
        XCTAssertTrue(MonitorPlacementCheck.seatCategories.contains("toilet"))
        XCTAssertFalse(PlacementGeometry.seatCategories.contains("toilet"))
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        XCTAssertEqual(zones.zones.map(\.thing), [.toilet])
        XCTAssertEqual(SensorSpotText.fartherFrom(.toilet), "A bit farther from the toilet")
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
