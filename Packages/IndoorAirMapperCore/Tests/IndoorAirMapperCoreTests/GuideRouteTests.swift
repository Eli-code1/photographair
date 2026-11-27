import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 116 (the owner, build 99: "the chevron arrows, while cool, seem to be kind of flaky, and I think you should
/// see if we can fix them so they don't like cut themselves off, and can understand contextually how to get around
/// in a space"). Made-up rooms, none of the owner's: a table between the person and the spot, an L-shaped room, two
/// rooms joined by a doorway, and the person walking along the route. The route keeps a sensible distance from
/// furniture and walls where the room allows it, goes through the middle of a door, starts at the person's feet,
/// stays the same while the person walks along it, and the strip reaches from near the feet to the route's end.
final class GuideRouteTests: XCTestCase {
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
        return RoomSurface(kind: .wall, transform: try transform(middle.x, 1.25, middle.y).rotatedAboutWorldY(radians: -atan2(along.y, along.x)),
                           dimensions: CodableVector3(x: simd_length(along), y: 2.5, z: 0))
    }

    private func walls(_ corners: [SIMD2<Float>]) throws -> [RoomSurface] {
        try corners.indices.map { try wall(from: corners[$0], to: corners[($0 + 1) % corners.count]) }
    }

    private func floor(x: ClosedRange<Float>, z: ClosedRange<Float>) throws -> RoomSurface {
        RoomSurface(kind: .floor, transform: try flat((x.lowerBound + x.upperBound) / 2, 0, (z.lowerBound + z.upperBound) / 2),
                    dimensions: CodableVector3(x: x.upperBound - x.lowerBound, y: z.upperBound - z.lowerBound, z: 0))
    }

    private func box(_ category: String, x: Float, z: Float, width: Float, depth: Float, height: Float) throws -> RoomObject {
        RoomObject(category: category, transform: try transform(x, height / 2, z), dimensions: CodableVector3(x: width, y: height, z: depth))
    }

    /// Every 5 cm along the way.
    private func samples(_ way: SensorSpotWay) -> [SIMD2<Float>] {
        zip(way.points, way.points.dropFirst()).flatMap { a, b -> [SIMD2<Float>] in
            let count = max(1, Int((simd_distance(a, b) / 0.05).rounded(.up)))
            return (0...count).map { step in
                let point = a + (b - a) * (Float(step) / Float(count))
                return SIMD2(point.x, point.z)
            }
        }
    }

    private func crossesAWall(_ way: SensorSpotWay, in geometry: RoomGeometry) -> Bool {
        let pieces = SensorSpotGuide.wallPieces(in: geometry)
        return zip(way.points, way.points.dropFirst()).contains { a, b in
            pieces.contains { SensorSpotGuide.segmentsCross(SIMD2(a.x, a.z), SIMD2(b.x, b.z), $0.0, $0.1) }
        }
    }

    // MARK: - A table between the person and the spot

    /// A room 6 by 5 m, a dining table 1.8 by 1.0 m in its middle, and the spot on a desk against the far wall.
    private func diningRoom() throws -> (geometry: RoomGeometry, table: RoomObject, desk: RoomObject, spot: SIMD3<Float>) {
        let table = try box("table", x: 3, z: 2.5, width: 1.8, depth: 1.0, height: 0.75)
        let desk = try box("table", x: 5.65, z: 2.5, width: 0.6, depth: 1.2, height: 0.75)
        let surfaces = try walls([SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 5), SIMD2(0, 5)]) + [try floor(x: 0...6, z: 0...5)]
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [table, desk], capturedAt: date)
        return (geometry, table, desk, SIMD3(5.65, 0.75, 2.5))
    }

    func testTheRouteGoesRoundATableWithRoomToWalkAndEndsByTheSpotsDesk() throws {
        let room = try diningRoom()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(0.8, 1.3, 2.4)))
        let table = try XCTUnwrap(SensorSpotGuide.footprint(of: room.table))
        let desk = try XCTUnwrap(SensorSpotGuide.footprint(of: room.desk))
        for point in samples(way) {
            XCTAssertGreaterThanOrEqual(table.distance(to: point), SensorSpotGuideConstants.preferredFurnitureClearanceMeters - 0.06,
                                        "hugs the table at \(point): the room has space to walk round it")
        }
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThanOrEqual(desk.distance(to: SIMD2(end.x, end.z)), SensorSpotGuideConstants.endBeforeTopMeters + 1e-3,
                                 "it ends where the person can reach the desk")
        XCTAssertGreaterThanOrEqual(desk.distance(to: SIMD2(end.x, end.z)), SensorSpotGuideConstants.furnitureClearanceMeters - 1e-3)
    }

    // MARK: - An L-shaped room

    func testTheRouteRoundsTheInsideCornerOfAnLShapedRoomClearOfTheWalls() throws {
        let corners: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 2.5), SIMD2(2.5, 2.5), SIMD2(2.5, 6), SIMD2(0, 6)]
        let table = try box("table", x: 1.25, z: 5.3, width: 1.0, depth: 0.6, height: 0.75)
        let surfaces = try walls(corners) + [try floor(x: 0...6, z: 0...6)]
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [table], capturedAt: date)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(1.25, 0.75, 5.3), targetObjectID: table.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(5.0, 1.3, 1.2)))
        XCTAssertFalse(crossesAWall(way, in: geometry))
        let pieces = SensorSpotGuide.wallPieces(in: geometry)
        for point in samples(way).dropFirst(2) {
            let nearest = pieces.map { SensorSpotGuide.distance(point, toSegment: $0) }.min() ?? .infinity
            XCTAssertGreaterThanOrEqual(nearest, SensorSpotGuideConstants.wallClearanceMeters + 0.08,
                                        "scrapes the wall at \(point): both arms are 2.5 m wide")
        }
        XCTAssertGreaterThanOrEqual(way.points.count, 3, "round the corner, not through it")
    }

    // MARK: - A doorway

    func testTheRouteGoesThroughTheMiddleOfTheDoor() throws {
        let doorMiddle = SIMD2<Float>(4, 1.45)
        var surfaces = try walls([SIMD2(0, 0), SIMD2(8, 0), SIMD2(8, 4), SIMD2(0, 4)])
        surfaces.append(try wall(from: SIMD2(4, 0), to: SIMD2(4, 4)))
        surfaces.append(try floor(x: 0...8, z: 0...4))
        surfaces.append(RoomSurface(kind: .door, transform: try transform(doorMiddle.x, 1.0, doorMiddle.y).rotatedAboutWorldY(radians: -.pi / 2),
                                    dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0)))
        let desk = try box("table", x: 7.5, z: 3.0, width: 0.6, depth: 1.2, height: 0.75)
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [desk], capturedAt: date)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(7.5, 0.75, 3.0), targetObjectID: desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(1.0, 1.3, 3.0)))
        XCTAssertFalse(crossesAWall(way, in: geometry))
        let crossing = try XCTUnwrap(zip(way.points, way.points.dropFirst()).first { $0.0.x < 4 && $0.1.x >= 4 })
        let t = (4 - crossing.0.x) / (crossing.1.x - crossing.0.x)
        let z = crossing.0.z + (crossing.1.z - crossing.0.z) * t
        XCTAssertEqual(z, doorMiddle.y, accuracy: 0.12, "through the middle of the door, not scraping a side")
    }

    // MARK: - From the person's feet

    func testTheRouteStartsAtThePersonsFeetEvenRightBesideAWallOrATable() throws {
        let room = try diningRoom()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        for feet in [SIMD3<Float>(0.12, 1.3, 2.5), SIMD3(3.0, 1.3, 1.9)] {
            let way = try XCTUnwrap(guide.way(from: feet), "from \(feet)")
            let first = try XCTUnwrap(way.points.first)
            XCTAssertEqual(SIMD2(first.x, first.z), SIMD2(feet.x, feet.z), "it starts at the feet, so the person is on it")
            XCTAssertEqual(way.progress(of: feet).offMeters, 0, accuracy: 1e-4)
        }
    }

    // MARK: - Steady

    func testWalkingAlongTheRouteNeverMakesItAgainAndTheStripReachesItsEnd() throws {
        let room = try diningRoom()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        let start = SIMD3<Float>(0.8, 1.3, 2.4)
        let way = try XCTUnwrap(guide.way(from: start))
        var search = SensorSpotWaySearch()
        search.started(from: start, at: 0)
        search.ended()
        let rounded = GuideRibbon.rounded(way.points)
        let total = zip(rounded, rounded.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        var now: TimeInterval = 0
        var walked: Float = 0
        var step = 0
        while walked < way.lengthMeters - 0.1 {
            walked += 0.2
            now += 0.5
            step += 1
            // The iPad sways a little from side to side as the person walks.
            var person = way.lookAhead(from: way.points[0], meters: walked)
            person.y = 1.3
            person.x += step % 2 == 0 ? 0.15 : -0.15
            XCTAssertFalse(search.shouldSearch(person: person, way: way, now: now), "walking along at \(walked) m: the same route")
            // Review S2: measured along the same rounded way the strip is drawn on.
            let progress = GuideRibbon.progressMeters(of: person, along: way.points)
            XCTAssertEqual(progress, SensorSpotWay(points: rounded, chevrons: []).progress(of: person).meters, accuracy: 1e-4)
            let from = GuideRibbon.startMeters(progressMeters: progress, totalMeters: total)
            XCTAssertLessThanOrEqual(from, progress + GuideRibbon.startAheadMeters + 1e-4, "it starts near the feet")
            guard total - progress > 0.05 else { continue }
            let drawing = try XCTUnwrap(GuideRibbon.drawing(along: way.points, fromMeters: from), "at \(walked) m the strip is there")
            XCTAssertEqual(drawing.startMeters + drawing.lengthMeters, total, accuracy: 0.01, "it reaches the route's end")
            XCTAssertGreaterThanOrEqual(drawing.lengthMeters, min(GuideRibbon.minimumShownMeters, total - progress) - 0.01,
                                        "never a stub of one chevron")
        }
        // Review S2: 0.1 m before the end, after every corner, the strip is still drawn.
        let nearTheEnd = SensorSpotWay(points: rounded, chevrons: []).lookAhead(from: rounded[0], meters: total - 0.1)
        let progress = GuideRibbon.progressMeters(of: nearTheEnd, along: way.points)
        XCTAssertEqual(progress, total - 0.1, accuracy: 0.02)
        XCTAssertNotNil(GuideRibbon.drawing(along: way.points, fromMeters: GuideRibbon.startMeters(progressMeters: progress, totalMeters: total)))
    }

    func testTheRouteIsMadeAgainOnlyOnceThePersonLeavesIt() {
        let way = SensorSpotWay(points: [SIMD3(0, 0, 0), SIMD3(4, 0, 0)], chevrons: [])
        var search = SensorSpotWaySearch()
        search.started(from: SIMD3(0, 1.3, 0), at: 0)
        search.ended()
        XCTAssertFalse(search.shouldSearch(person: SIMD3(2, 1.3, 0.6), way: way, now: 5), "0.6 m off: a person walking wide of it")
        XCTAssertTrue(search.shouldSearch(person: SIMD3(2, 1.3, CO2GuideConstants.routeLeaveMeters + 0.1), way: way, now: 5),
                      "off it by more than \(CO2GuideConstants.routeLeaveMeters) m: a new one")
        XCTAssertTrue(search.shouldSearch(person: SIMD3(2, 1.3, 0.1), way: way, wayIsOpen: false, now: 5), "the old route is blocked")
    }

    func testNoNewRouteKeepsTheOldOne() {
        let old = SensorSpotWay(points: [SIMD3(0, 0, 0), SIMD3(4, 0, 0)], chevrons: [])
        let new = SensorSpotWay(points: [SIMD3(1, 0, 0), SIMD3(4, 0, 0)], chevrons: [])
        XCTAssertEqual(SensorSpotWaySearch.kept(nil, old: old), old, "by the spot, or boxed in: the old route still leads there")
        XCTAssertEqual(SensorSpotWaySearch.kept(new, old: old), new)
        XCTAssertNil(SensorSpotWaySearch.kept(nil, old: nil))
    }

    func testARouteThroughATableIsNotOpenAndThePlannedOneIs() throws {
        let room = try diningRoom()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.desk.id))
        let straight = SensorSpotWay(points: [SIMD3(0.8, 0, 2.5), SIMD3(5.0, 0, 2.5)], chevrons: [])
        XCTAssertFalse(guide.isOpen(straight))
        XCTAssertTrue(guide.isOpen(try XCTUnwrap(guide.way(from: SIMD3(0.8, 1.3, 2.4)))))
    }

    // MARK: - The strip's start

    func testTheStripStartsJustAheadOfTheFeetAndShowsAtLeastAFewChevrons() {
        XCTAssertEqual(GuideRibbon.startMeters(progressMeters: 0, totalMeters: 4), GuideRibbon.startAheadMeters, accuracy: 1e-5)
        XCTAssertLessThanOrEqual(GuideRibbon.startAheadMeters, 0.5, "near the feet, not where a chest-high iPad first sees the floor")
        // A short route still shows its last stretch, not one chevron or nothing (the owner's "cut themselves off").
        XCTAssertEqual(GuideRibbon.startMeters(progressMeters: 0.2, totalMeters: 1.2), 1.2 - GuideRibbon.minimumShownMeters, accuracy: 1e-5)
        // Less than that left: all of it from the person's place, never behind them.
        XCTAssertEqual(GuideRibbon.startMeters(progressMeters: 0.5, totalMeters: 1.2), 0.5, accuracy: 1e-5)
        // Past where the last stretch begins: from the person's place on it.
        XCTAssertEqual(GuideRibbon.startMeters(progressMeters: 1.0, totalMeters: 1.2), 1.0, accuracy: 1e-5)
        XCTAssertEqual(GuideRibbon.startMeters(progressMeters: -1, totalMeters: 0.3), 0, accuracy: 1e-5)
    }
}
