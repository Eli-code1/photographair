import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 122 (the owner, build 101): "the box is too high above the countertop", "the arrows arent going around
/// furniture sometimes", "Really it's more that the arrows shouldnt go through walls if possible", and "there was a
/// green circle on the floor and I dont know why". Made-up rooms and made-up readings, none of the owner's.
final class GuideTask122Tests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 0)
    private let floorY = LiveTopsRoom.floorY
    private let up = LiveTopsRoom.up

    // MARK: - The sensor stands on the real top

    func testTheSensorStandsOnTheRealTopNotOnTheLiftedGreen() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
        let rectangle = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }?.rectangles.first)
        let level = rectangle.transform.position.y
        let point = SIMD3<Float>(rectangle.transform.position.x, level, rectangle.transform.position.z)
        let base = SensorGhost.standingPoint(point, spots: spots).y
        XCTAssertGreaterThanOrEqual(base, level, "never inside the top")
        XCTAssertLessThanOrEqual(base - level, 0.01, "on the top within a centimetre, not 2.5 cm up on the drawn green")
    }

    func testAReadingThatWandersWithinTheTopsOwnBandKeepsTheSensorOnTheTop() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
        let rectangle = try XCTUnwrap(spots.patches.first { $0.objectID == table.id }?.rectangles.first)
        let level = rectangle.transform.position.y
        let point = SIMD3<Float>(rectangle.transform.position.x, level, rectangle.transform.position.z)
        let onTheTop = SensorGhost.standingPoint(point, spots: spots).y
        // The LiDAR's reading of one top wanders by a few centimetres from one second to the next.
        // The review of task 122: a thing 3 cm or more over the top keeps its own height.
        for offset: Float in [-0.03, -0.015, 0.012, 0.025, 0.029] {
            XCTAssertEqual(SensorGhost.standingPoint(point + SIMD3(0, offset, 0), spots: spots).y, onTheTop, accuracy: 1e-5,
                           "a reading \(offset * 100) cm off the top: the sensor stays put")
        }
        let book = point + SIMD3(0, 0.06, 0)
        XCTAssertEqual(SensorGhost.standingPoint(book, spots: spots).y, book.y + SensorGhost.standLiftMeters(onDrawnGreen: false),
                       accuracy: 1e-5, "a book 6 cm high keeps its own height")
    }

    func testTheGreensHeightHoldsStillWhileTheReadingsOfOneTopWander() throws {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let realTop = floorY + 0.75 - 0.02
        let places: [SIMD2<Float>] = [SIMD2(1.05, 1.3), SIMD2(1.35, 1.65), SIMD2(1.65, 1.35), SIMD2(1.95, 1.7), SIMD2(1.2, 1.5), SIMD2(1.8, 1.5)]
        var drawn: [Float] = []
        // Each look of the camera reads the whole top a little high or a little low (the two readings 2.2 cm apart).
        for pass in 0..<30 {
            let offset: Float = pass % 2 == 0 ? -0.011 : 0.011
            for (index, place) in places.enumerated() {
                live.read(SIMD3(place.x, realTop + offset, place.y), normal: up, at: Double(pass * places.count + index) * 0.1)
            }
            if pass >= 6, let y = live.state(of: table.id).drawnY { drawn.append(y) }
        }
        XCTAssertFalse(drawn.isEmpty)
        let low = try XCTUnwrap(drawn.min()), high = try XCTUnwrap(drawn.max())
        XCTAssertLessThan(high - low, MonitorSpotLiveTops.redrawMeters, "the green and the sensor don't hop with each look")
        // Second review of task 122: one held median. The bound: it lies no farther from the middle of the two readings
        // than half the gap between them (1.1 cm here), since it is held where it was first read and moves only for a
        // change that lasts 2 s, which alternating readings never are.
        XCTAssertEqual(drawn[drawn.count - 1], realTop, accuracy: 0.011 + 1e-3, "within half the gap between the two readings")
    }

    func testTheAimWanderingOverATopNeverReshapesItsGreen() throws {
        // The box reaches 10 cm past the desk's back edge, so a few looks see the floor there.
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.8, height: 0.85)
        let geometry = try LiveTopsRoom.room([table])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        var live = MonitorSpotLiveTops(spots: spots, geometry: geometry)
        let deskY = floorY + 0.75
        LiveTopsRoom.look(&live, from: SIMD3(1.5, floorY + 1.5, 0.6), at: [LiveTopsRoom.Surface(y: deskY, x: 0.9...2.1, z: 1.1...1.7)],
                          start: 0, seconds: 15)
        XCTAssertTrue(live.isSettled, "every probe was taken")
        let before = live.shown(spots)
        // The person aims all over the desk, as one does while placing; each look reads where the aim lands.
        var seed: UInt64 = 12_345
        func next() -> Float {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(seed >> 40) / Float(1 << 24)
        }
        for look in 0..<120 {
            let aim = SIMD3<Float>(0.95 + 1.1 * next(), deskY + (next() - 0.5) * 0.02, 1.12 + 0.56 * next())
            live.read(aim, normal: up, from: .aim)
            XCTAssertEqual(live.shown(spots), before, "look \(look): the green keeps its shape")
        }
    }

    // MARK: - No green on the floor

    func testAMarkedSpotOnTheFloorDrawsNoGreen() throws {
        let geometry = try LiveTopsRoom.room([])
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let marked = try XCTUnwrap(spots.fallback, "a room with no tops still has its spot, for the words")
        XCTAssertNil(marked.objectID)
        XCTAssertTrue(spots.drawings.isEmpty, "no green square on the floor")
        XCTAssertTrue(spots.outlineDrawings.isEmpty, "no dashed ring on the floor")
        XCTAssertFalse(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: nil, ringDiameterMeters: 0.2, isPlaced: false,
                                         targetIsOnTheFloor: true), "no ring on the floor")
        XCTAssertTrue(GuideRing.isShown(stage: .close, ghostDistanceFromSpotMeters: nil, ringDiameterMeters: 0.2, isPlaced: false,
                                        targetIsOnTheFloor: false))
        XCTAssertFalse(SensorGhost.glowsGreen(fitsTheGreen: true, onTheFloor: true), "no green glow on the floor")
        XCTAssertTrue(SensorGhost.glowsGreen(fitsTheGreen: true, onTheFloor: false))
        XCTAssertFalse(SensorGhost.glowsGreen(fitsTheGreen: false, onTheFloor: false))
    }

    func testAMarkedSpotOnATopIsStillDrawn() throws {
        // A top that breaks a rule everywhere (too small for a patch) still gets its marked square.
        let stool = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 0.12, depth: 0.12, height: 0.6)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([stool]), vents: [])
        let marked = try XCTUnwrap(spots.fallback, "the stool gets a marked spot")
        XCTAssertNotNil(marked.objectID, "the marked spot is on the stool")
        XCTAssertFalse(spots.drawings.isEmpty)
    }

    // MARK: - The arrows never cross a wall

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

    /// Two rooms 3 by 3 m side by side (x 0 to 3 and 3 to 6), one floor under both as a scan of two rooms gives, the
    /// wall between them with a door at its far end (z 2.2 to 3.0). Room A has a bathtub along the wall between, a
    /// vanity with the spot against its west wall and a toilet; room B a bed.
    private struct TwoRooms {
        var geometry: RoomGeometry
        var vanity: RoomObject
        var spot: SIMD3<Float>
        var furniture: [RoomObject]
    }

    private func twoRooms() throws -> TwoRooms {
        var surfaces: [RoomSurface] = []
        for (a, b) in [(SIMD2<Float>(0, 0), SIMD2<Float>(6, 0)), (SIMD2(6, 0), SIMD2(6, 3)), (SIMD2(6, 3), SIMD2(0, 3)),
                       (SIMD2(0, 3), SIMD2(0, 0)), (SIMD2(3, 0), SIMD2(3, 3))] {
            surfaces.append(try wall(from: a, to: b))
        }
        surfaces.append(RoomSurface(kind: .door, transform: try transform(3, 1.0, 2.6).rotatedAboutWorldY(radians: -.pi / 2),
                                    dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0)))
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(3, 0, 1.5, 1)
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 6, y: 3, z: 0)))
        let tub = try box("bathtub", x: 2.6, z: 1.0, width: 0.75, depth: 1.6, height: 0.55)
        let vanity = try box("storage", x: 0.3, z: 1.5, width: 0.55, depth: 0.9, height: 0.8)
        let toilet = try box("toilet", x: 1.5, z: 0.35, width: 0.45, depth: 0.7, height: 0.8)
        let bed = try box("bed", x: 4.5, z: 1.0, width: 1.4, depth: 2.0, height: 0.6)
        let furniture = [tub, vanity, toilet, bed]
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: furniture, capturedAt: date)
        return TwoRooms(geometry: geometry, vanity: vanity, spot: SIMD3(0.3, 0.8, 1.5), furniture: furniture)
    }

    private func crossings(_ points: [SIMD3<Float>], _ pieces: [(SIMD2<Float>, SIMD2<Float>)]) -> Int {
        zip(points, points.dropFirst()).filter { a, b in
            pieces.contains { SensorSpotGuide.segmentsCross(SIMD2(a.x, a.z), SIMD2(b.x, b.z), $0.0, $0.1) }
        }.count
    }

    func testFromInsideABathtubAgainstAWallTheRouteStaysOnThePersonsSideOfTheWall() throws {
        let room = try twoRooms()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.vanity.id))
        let pieces = SensorSpotGuide.wallPieces(in: room.geometry)
        // Standing in the tub's box by the wall between the rooms: the free floor across the wall is nearer than the
        // free floor in front of the tub.
        let way = try XCTUnwrap(guide.way(from: SIMD3(2.85, 1.3, 1.0)))
        XCTAssertEqual(crossings(way.points, pieces), 0, "never through the wall into the next room: \(way.points)")
        XCTAssertLessThan(way.lengthMeters, 3.5, "straight across this room, not round through the other one")
    }

    func testFromEveryStartTheRouteCrossesNoWall() throws {
        let room = try twoRooms()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.vanity.id))
        let pieces = SensorSpotGuide.wallPieces(in: room.geometry)
        for x in stride(from: Float(0.05), through: 5.95, by: 0.15) {
            for z in stride(from: Float(0.05), through: 2.95, by: 0.15) {
                guard let way = guide.way(from: SIMD3(x, 1.3, z)) else { continue }
                XCTAssertEqual(crossings(way.points, pieces), 0, "from (\(x), \(z)): \(way.points)")
                XCTAssertEqual(crossings(guide.stripPoints(for: way), pieces), 0, "the step on to the table from (\(x), \(z))")
            }
        }
    }

    // MARK: - The chevrons drawn never lie on a wall or a piece of furniture

    /// Points over a chevron's whole piece, its length along `heading` and its width across.
    private func body(of chevron: GuideChevronTrail.Chevron) -> [SIMD2<Float>] {
        let along = SIMD2(chevron.heading.x, chevron.heading.z)
        let across = SIMD2(-along.y, along.x)
        let middle = SIMD2(chevron.center.x, chevron.center.z)
        let half = SIMD2(GuideChevronTrail.lengthMeters, GuideChevronTrail.widthMeters) / 2
        return [-1, -0.5, 0, 0.5, 1].flatMap { (a: Float) in [-1, -0.5, 0, 0.5, 1].map { (b: Float) in middle + along * (a * half.x) + across * (b * half.y) } }
    }

    func testFromEveryStartNoChevronIsDrawnOnAWallOrOnFurniture() throws {
        let room = try twoRooms()
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: room.geometry, target: room.spot, targetObjectID: room.vanity.id))
        let pieces = SensorSpotGuide.wallPieces(in: room.geometry)
        let footprints = room.furniture.compactMap(SensorSpotGuide.footprint(of:))
        var drawnAnything = 0
        for x in stride(from: Float(0.05), through: 5.95, by: 0.15) {
            for z in stride(from: Float(0.05), through: 2.95, by: 0.15) {
                let person = SIMD3<Float>(x, 1.3, z)
                guard let way = guide.way(from: person) else { continue }
                let strip = guide.stripPoints(for: way)
                let trail = GuideChevronTrail(points: strip, blocked: guide.chevronBlockedMeters(along: strip))
                let progress = SensorSpotWay(points: trail.points, chevrons: []).progress(of: person).meters
                let start = GuideRibbon.startMeters(progressMeters: progress, totalMeters: trail.totalMeters)
                for seconds in [0.0, 0.9, 1.9, 2.8] {
                    for chevron in trail.chevrons(fromMeters: start, toMeters: trail.totalMeters, atSeconds: seconds) {
                        drawnAnything += 1
                        for point in body(of: chevron) {
                            XCTAssertFalse(footprints.contains { $0.distance(to: point) <= 0 },
                                           "from (\(x), \(z)) a chevron at \(chevron.center) lies on furniture")
                            XCTAssertFalse(pieces.contains { SensorSpotGuide.distance(point, toSegment: $0) < 0.005 },
                                           "from (\(x), \(z)) a chevron at \(chevron.center) lies on a wall")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(drawnAnything, 500, "the arrows are still drawn")
    }

    func testAChevronFadesInAndOutRoundAPartItMayNotBeDrawnOn() {
        let points = [SIMD3<Float>(0, 0, 0), SIMD3(3, 0, 0)]
        let trail = GuideChevronTrail(points: points, blocked: [1.0...1.4])
        let chevrons = trail.chevrons(fromMeters: 0, toMeters: 3, atSeconds: nil)
        XCTAssertFalse(chevrons.contains { $0.alongMeters >= 1.0 && $0.alongMeters <= 1.4 }, "none on the blocked part")
        let near = chevrons.filter { abs($0.alongMeters - 1.0) < GuideChevronTrail.fadeMeters || abs($0.alongMeters - 1.4) < GuideChevronTrail.fadeMeters }
        XCTAssertTrue(near.allSatisfy { $0.opacity < 1 }, "faded beside it, never cut")
        XCTAssertEqual(GuideChevronTrail(points: points).chevrons(fromMeters: 0, toMeters: 3, atSeconds: nil).count,
                       GuideChevronTrail(points: points, blocked: []).chevrons(fromMeters: 0, toMeters: 3, atSeconds: nil).count)
    }

    // MARK: - The arrows reach the spot, or point straight at it

    private func plainRoom(_ objects: [RoomObject], wallsBetween: [(SIMD2<Float>, SIMD2<Float>)] = []) throws -> RoomGeometry {
        var surfaces: [RoomSurface] = []
        for (a, b) in [(SIMD2<Float>(0, 0), SIMD2<Float>(6, 0)), (SIMD2(6, 0), SIMD2(6, 5)), (SIMD2(6, 5), SIMD2(0, 5)), (SIMD2(0, 5), SIMD2(0, 0))] + wallsBetween {
            surfaces.append(try wall(from: a, to: b))
        }
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(3, 0, 2.5, 1)
        surfaces.append(RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: 6, y: 5, z: 0)))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: date)
    }

    func testBesideALongCabinetsFarEndTheWayStillLeadsToTheSpot() throws {
        // A sideboard 2.4 m long against the north wall, the spot near its east end.
        let board = try box("storage", x: 3, z: 4.7, width: 2.4, depth: 0.5, height: 0.9)
        let geometry = try plainRoom([board])
        let spot = SIMD3<Float>(3.95, 0.9, 4.7)
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: spot, targetObjectID: board.id))
        let person = SIMD3<Float>(2.0, 1.3, 4.15)
        XCTAssertFalse(guide.isWithinReach(person), "by the board's far end the spot is 2 m away")
        let way = try XCTUnwrap(guide.way(from: person), "a way along the board")
        let end = try XCTUnwrap(way.points.last)
        XCTAssertLessThan(simd_distance(SIMD2(end.x, end.z), SIMD2(spot.x, spot.z)), 0.25 + SensorSpotGuideConstants.endBeforeTopMeters + 0.16,
                          "it ends in front of the spot, not at the board's far end")
    }

    func testBoxedInByFurnitureTheArrowsLeadStraightTowardTheSpot() throws {
        // The person stands in a gap between four boxes too narrow to walk out of; the spot's desk across the room.
        let boxes = [try box("storage", x: 1.0, z: 2.5, width: 0.4, depth: 1.2, height: 0.9), try box("storage", x: 2.0, z: 2.5, width: 0.4, depth: 1.2, height: 0.9),
                     try box("storage", x: 1.5, z: 1.95, width: 1.4, depth: 0.3, height: 0.9), try box("storage", x: 1.5, z: 3.05, width: 1.4, depth: 0.3, height: 0.9)]
        let desk = try box("table", x: 5.5, z: 2.5, width: 0.6, depth: 1.2, height: 0.75)
        let geometry = try plainRoom(boxes + [desk])
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(5.5, 0.75, 2.5), targetObjectID: desk.id))
        let way = try XCTUnwrap(guide.way(from: SIMD3(1.5, 1.3, 2.5)), "never nothing while the spot is out of reach")
        XCTAssertTrue(way.isStraightLine)
        XCTAssertGreaterThan(way.lengthMeters, 3)
    }

    func testBoxedInWithAWallBetweenNothingIsDrawnPastTheWall() throws {
        let boxes = [try box("storage", x: 1.0, z: 2.5, width: 0.4, depth: 1.2, height: 0.9), try box("storage", x: 2.0, z: 2.5, width: 0.4, depth: 1.2, height: 0.9),
                     try box("storage", x: 1.5, z: 1.95, width: 1.4, depth: 0.3, height: 0.9), try box("storage", x: 1.5, z: 3.05, width: 1.4, depth: 0.3, height: 0.9)]
        let desk = try box("table", x: 5.5, z: 2.5, width: 0.6, depth: 1.2, height: 0.75)
        // A wall from end to end between the person and the desk, no door.
        let geometry = try plainRoom(boxes + [desk], wallsBetween: [(SIMD2(3.5, 0), SIMD2(3.5, 5))])
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(5.5, 0.75, 2.5), targetObjectID: desk.id))
        XCTAssertNil(guide.way(from: SIMD3(1.5, 1.3, 2.5)), "the big arrow points the way instead")
    }

    // MARK: - A calm line under the aim

    func testOnTheFloorBesideABedTheLineSaysToRaiseIt() throws {
        let bed = try LiveTopsRoom.standing("bed", x: 1.5, z: 1.0, width: 1.4, depth: 1.9, height: 0.55)
        let zones = MonitorPlacementZones(geometry: try LiveTopsRoom.room([bed]), vents: [])
        let aim = try XCTUnwrap(zones.aim(at: SIMD3(1.5, floorY, 2.3)))
        XCTAssertEqual(aim.look, .advice(.raiseToHeadHeight), "what to do first, wherever the bed is: \(aim.line)")
    }
}
