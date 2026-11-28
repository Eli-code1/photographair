import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b91: the camera shows where the CO2 sensor can go, on the tops of tables, desks, nightstands and dressers,
/// instead of where it can't. A patch is the part of a top where every rule of the check passes, sampled on the
/// check's own grid, so the green and the aim marker never disagree. When no top passes, one spot is still marked.
final class MonitorPlacementSpotsTests: XCTestCase {
    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    /// A floor lies flat: its rectangle is in its local XY plane, so it is turned a quarter about x.
    private func flat(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(x, y, z, 1)
        return try SpatialTransform(validating: matrix)
    }

    private let date = Date(timeIntervalSince1970: 0)

    private func vent(_ type: HVACType, at transform: SpatialTransform, width: Double? = nil, height: Double? = nil) -> HVACAnnotation {
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        return HVACAnnotation(type: type, transform: transform, widthMeters: width, heightMeters: height, detectionMethod: .manual,
                              userConfirmed: true, createdAt: date, updatedAt: date, provenance: provenance)
    }

    /// Four walls 2.5 m high around a 4 m by 4.5 m floor at 0 (x 0 to 4, z 0 to 4.5).
    private func walls() throws -> [RoomSurface] {
        [
            RoomSurface(kind: .wall, transform: try transform(2, 1.25, 0), dimensions: CodableVector3(x: 4, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(2, 1.25, 4.5), dimensions: CodableVector3(x: 4, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, 1.25, 2.25).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 4.5, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(4, 1.25, 2.25).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 4.5, y: 2.5, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(2, 0, 2.25), dimensions: CodableVector3(x: 4, y: 4.5, z: 0)),
        ]
    }

    /// A made-up ordinary bedroom, not the owner's: a queen bed against the far wall, a nightstand beside it, a desk
    /// against the left wall with its chair, a dresser against the near wall, a door in the near wall, a window in
    /// the right wall and a supply high on the near wall.
    private struct Bedroom {
        var geometry: RoomGeometry
        var vents: [HVACAnnotation]
        var bed: RoomObject
        var nightstand: RoomObject
        var desk: RoomObject
        var chair: RoomObject
        var dresser: RoomObject
    }

    private func bedroom() throws -> Bedroom {
        // x 1.2 to 2.8, z 2.5 to 4.5.
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        // Right beside the bed, so all of it is within a metre of it.
        let nightstand = RoomObject(category: "storage", transform: try transform(0.9, 0.275, 4.25), dimensions: CodableVector3(x: 0.45, y: 0.55, z: 0.4))
        // x 0 to 0.6, z 0.9 to 2.1: all of it within a metre of its chair.
        let desk = RoomObject(category: "table", transform: try transform(0.3, 0.375, 1.5), dimensions: CodableVector3(x: 0.6, y: 0.75, z: 1.2))
        let chair = RoomObject(category: "chair", transform: try transform(0.95, 0.45, 1.5), dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5))
        // x 0.5 to 1.5, z 0 to 0.5: the part nearest the wall is more than a metre from the chair.
        let dresser = RoomObject(category: "storage", transform: try transform(1.0, 0.4, 0.25), dimensions: CodableVector3(x: 1.0, y: 0.8, z: 0.5))
        var surfaces = try walls()
        surfaces.append(RoomSurface(kind: .door, transform: try transform(3.4, 1.0, 0), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0.05)))
        surfaces.append(RoomSurface(kind: .window, transform: try transform(4, 1.5, 3.5).rotatedAboutWorldY(radians: .pi / 2),
                                    dimensions: CodableVector3(x: 1.0, y: 1.2, z: 0)))
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [bed, nightstand, desk, chair, dresser], capturedAt: date)
        let supply = vent(.supply, at: try transform(2.0, 2.35, 0.02), width: 0.3, height: 0.15)
        return Bedroom(geometry: geometry, vents: [supply], bed: bed, nightstand: nightstand, desk: desk, chair: chair, dresser: dresser)
    }

    private func check(_ point: SIMD3<Float>, _ room: Bedroom) -> MonitorPlacementCheck {
        MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: room.geometry, vents: room.vents)
    }

    // MARK: - The good patches

    func testAnOrdinaryBedroomHasAGoodPatchOnATopAndNoneOnTheFloor() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        XCTAssertFalse(spots.patches.isEmpty)
        XCTAssertNil(spots.fallback, "a room with a good patch needs no fallback")
        let tops: Set<UUID> = [room.nightstand.id, room.desk.id, room.dresser.id]
        for patch in spots.patches {
            XCTAssertTrue(tops.contains(patch.objectID), "a patch lies on a top, never on the floor or a bed")
            XCTAssertGreaterThan(patch.topY, 0.4)
            XCTAssertFalse(patch.points.isEmpty)
            for point in patch.points {
                XCTAssertEqual(point.y, patch.topY, accuracy: 1e-5)
                XCTAssertEqual(check(point, room).verdict, .fine, "\(point)")
            }
        }
        // The dresser's half by the wall passes; the nightstand by the bed and the desk by its chair don't.
        let dresser = try XCTUnwrap(spots.patches.first { $0.objectID == room.dresser.id })
        XCTAssertNil(spots.patches.first { $0.objectID == room.nightstand.id })
        XCTAssertNil(spots.patches.first { $0.objectID == room.desk.id })
        XCTAssertEqual(dresser.topY, 0.8, accuracy: 1e-5)
        // The 25 cm strip by the wall, and two cells at its far corner where the chair's metre ends sooner. Task 116:
        // 5 cm in from the top's edge, so 0.9 m by 0.2 m and one corner cell.
        XCTAssertEqual(dresser.areaSquareMeters, 0.9 * 0.2 + 0.05 * 0.05, accuracy: 1e-4)
        XCTAssertTrue(dresser.points.allSatisfy { $0.z < 0.3 })
        // One best patch: the one with the most room.
        XCTAssertEqual(spots.patches.filter(\.isBest).count, 1)
        let best = try XCTUnwrap(spots.best)
        XCTAssertEqual(best.areaSquareMeters, spots.patches.map(\.areaSquareMeters).max() ?? 0, accuracy: 1e-9)
    }

    /// Every grid point of every top: in a patch exactly when the check passes it (task 116: and its cell lies 5 cm in
    /// from the top's edge). The green and the check agree.
    func testEveryPointOfATopIsInAPatchExactlyWhenTheCheckPassesIt() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        let inPatches = spots.patches.flatMap(\.points)
        for top in [room.nightstand, room.desk, room.dresser] {
            let grid = try XCTUnwrap(TopGrid(top))
            XCTAssertGreaterThan(grid.columns * grid.rows, 20)
            for row in 0..<grid.rows {
                for column in 0..<grid.columns {
                    let point = grid.point(column: column, row: row)
                    let passes = check(point, room).verdict == .fine && grid.isInFromTheEdge(column: column, row: row)
                    let drawn = inPatches.contains { simd_distance($0, point) < 1e-4 }
                    XCTAssertEqual(drawn, passes, "\(top.category) at \(point)")
                }
            }
        }
    }

    func testTheGridIsFiveCentimetresOrLessAndCoversTheWholeTop() throws {
        let room = try bedroom()
        let points = MonitorPlacementSpots.gridPoints(on: room.dresser)
        // 1.0 m by 0.5 m at 5 cm: 20 by 10 cells, their middles 2.5 cm in from every edge.
        XCTAssertEqual(points.count, 200)
        XCTAssertEqual(points.map(\.x).min() ?? 0, 0.525, accuracy: 1e-4)
        XCTAssertEqual(points.map(\.x).max() ?? 0, 1.475, accuracy: 1e-4)
        XCTAssertEqual(points.map(\.z).min() ?? 0, 0.025, accuracy: 1e-4)
        XCTAssertEqual(MonitorPlacementSpots.gridSpacingMeters, 0.05)
    }

    /// The drawn rectangles are the patch's cells, joined: their area is the patch's, each lies on the top, and every
    /// patch point is inside exactly one of them.
    func testTheRectanglesAreThePatchCellsJoined() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        for patch in spots.patches {
            let area = patch.rectangles.reduce(0) { $0 + Double($1.width * $1.depth) }
            XCTAssertEqual(area, patch.areaSquareMeters, accuracy: 1e-4)
            for rectangle in patch.rectangles {
                XCTAssertEqual(rectangle.transform.position.y, patch.topY, accuracy: 1e-5)
            }
            for point in patch.points {
                XCTAssertEqual(patch.rectangles.filter { $0.contains(point) }.count, 1, "\(point)")
            }
        }
        // The dresser's strip is one rectangle along the wall, and its corner one more. Task 116: 5 cm in from the
        // top's edge, so 0.9 m along and 20 cm deep, and the corner one cell.
        let dresser = try XCTUnwrap(spots.patches.first { $0.objectID == room.dresser.id })
        XCTAssertEqual(dresser.rectangles.count, 2)
        XCTAssertEqual(dresser.rectangles[0].width, 0.9, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[0].depth, 0.2, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[0].transform.position.z, 0.15, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[1].width, 0.05, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[1].depth, 0.05, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[1].transform.position.x, 1.425, accuracy: 1e-4)
    }

    func testATurnedTableKeepsItsTurnAndTheLargerPatchIsTheBest() throws {
        let turned = try transform(2.0, 0.375, 2.0).rotatedAboutWorldY(radians: 0.4)
        let table = RoomObject(category: "table", transform: turned, dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.8))
        let side = RoomObject(category: "Table ", transform: try transform(3.5, 0.35, 2.5), dimensions: CodableVector3(x: 0.4, y: 0.7, z: 0.4))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [side, table], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.count, 2)
        let big = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        // Task 116: all of it but 5 cm round its edge.
        XCTAssertEqual(big.areaSquareMeters, 1.1 * 0.7, accuracy: 1e-4)
        XCTAssertTrue(big.isBest)
        XCTAssertFalse(try XCTUnwrap(spots.patches.first { $0.objectID == side.id }).isBest)
        for rectangle in big.rectangles {
            let x = rectangle.transform.simdMatrix.columns.0
            let tableX = turned.simdMatrix.columns.0
            XCTAssertEqual(simd_dot(SIMD3(x.x, x.y, x.z), SIMD3(tableX.x, tableX.y, tableX.z)), 1, accuracy: 1e-5)
        }
    }

    func testAThingStandingOnATopAndATopOutsideTheWallsAreLeftOut() throws {
        let dresser = RoomObject(category: "storage", transform: try transform(2.0, 0.4, 2.0), dimensions: CodableVector3(x: 1.0, y: 0.8, z: 0.5))
        // A television on the left half of the dresser.
        let television = RoomObject(category: "television", transform: try transform(1.75, 1.1, 2.0), dimensions: CodableVector3(x: 0.5, y: 0.6, z: 0.1))
        // A table the scan saw through a door, outside the room.
        let outside = RoomObject(category: "table", transform: try transform(5.5, 0.375, 2.0), dimensions: CodableVector3(x: 0.8, y: 0.75, z: 0.8))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [dresser, television, outside], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.map(\.objectID), [dresser.id])
        let patch = try XCTUnwrap(spots.patches.first)
        XCTAssertFalse(patch.points.contains { abs($0.x - 1.75) < 0.25 && abs($0.z - 2.0) < 0.05 })
        XCTAssertGreaterThan(patch.points.count, 100)
    }

    // MARK: - Never the whole room

    func testATableInsideAMetreOfTheBedStillGetsOneSpotTheBestInTheRoom() throws {
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        // x 0.675 to 1.125, beside the bed's left side at x 1.2.
        let nightstand = RoomObject(category: "table", transform: try transform(0.9, 0.275, 4.25), dimensions: CodableVector3(x: 0.45, y: 0.55, z: 0.4))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [bed, nightstand], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let fallback = try XCTUnwrap(spots.fallback)
        XCTAssertEqual(fallback.objectID, nightstand.id)
        XCTAssertEqual(fallback.position.y, 0.55, accuracy: 1e-5)
        // It breaks one rule (the bed), and it is the point of the top farthest from the bed.
        XCTAssertEqual(fallback.check.verdict, .advice([.fartherFromSeatOrBed]))
        // Task 116: its square starts 5 cm in from the edge nearest that point, so the sensor lies on the top. Task 132:
        // the point is the square's middle, 10 cm further in, so the sensor has room on every side.
        XCTAssertEqual(fallback.rectangle.transform.position.x - fallback.rectangle.width / 2, 0.675 + MonitorPlacementSpots.edgeMarginMeters, accuracy: 1e-4)
        XCTAssertEqual(fallback.position.x, 0.675 + MonitorPlacementSpots.edgeMarginMeters + MonitorPlacementSpots.fallbackSideMeters / 2, accuracy: 1e-4)
        XCTAssertEqual(fallback.check, MonitorPlacementCheck.check(position: CodableVector3(fallback.position), statedHeightMeters: nil, geometry: geometry, vents: []))
        // The spot lies on the top and contains its own point.
        XCTAssertTrue(fallback.rectangle.contains(fallback.position))
        XCTAssertEqual(fallback.rectangle.transform.position.y, 0.55, accuracy: 1e-5)
        XCTAssertLessThanOrEqual(fallback.rectangle.width, 0.45 + 1e-5)

        // The aim marker over it says so, in green; off it, it says what to change.
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        let aim = try XCTUnwrap(zones.aim(at: fallback.position))
        XCTAssertEqual(aim.look, .bestInRoom)
        XCTAssertTrue(aim.isGood)
        XCTAssertEqual(aim.line, "Best spot in this room")
        XCTAssertEqual(aim.symbol, "checkmark")
        XCTAssertEqual(aim.messageKind, .information)
        let off = try XCTUnwrap(zones.aim(at: SIMD3(1.1, 0.55, 4.1)))
        XCTAssertEqual(off.look, .advice(.fartherFromSeatOrBed))
        XCTAssertEqual(off.line, "A bit farther from the bed")
        XCTAssertEqual(zones.spots, spots)
    }

    func testARoomWithNoTopsGetsOneSpotOnTheFloor() throws {
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        let chair = RoomObject(category: "chair", transform: try transform(0.5, 0.45, 0.5), dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5))
        var surfaces = try walls()
        surfaces.append(RoomSurface(kind: .door, transform: try transform(3.4, 1.0, 0), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0.05)))
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [bed, chair], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        let fallback = try XCTUnwrap(spots.fallback)
        XCTAssertNil(fallback.objectID, "on the floor")
        XCTAssertEqual(fallback.position.y, 0, accuracy: 1e-5)
        XCTAssertTrue((0...4).contains(fallback.position.x))
        XCTAssertTrue((0...4.5).contains(fallback.position.z))
        // The floor only breaks the height rule here: there is floor more than a metre from the bed, the chair and
        // the door.
        XCTAssertEqual(fallback.check.verdict, .advice([.raiseToHeadHeight]))
        let aim = try XCTUnwrap(MonitorPlacementZones(geometry: geometry, vents: []).aim(at: fallback.position))
        XCTAssertEqual(aim.line, SensorSpotText.bestInRoom)
    }

    func testNoRoomNoSpots() {
        let spots = MonitorPlacementSpots.find(geometry: nil, vents: [])
        XCTAssertTrue(spots.patches.isEmpty)
        XCTAssertNil(spots.fallback)
        XCTAssertNil(spots.best)
    }

    // MARK: - Fix round 1

    /// The controller's ruling: only tops from 0.5 m up to 1.25 m (task 122, was 1.5 m), which a person sees from above
    /// and can reach.
    func testATallWardrobeTopIsNeverDrawnOrChosenEvenWithMoreRoom() throws {
        let table = RoomObject(category: "table", transform: try transform(1.0, 0.375, 1.5), dimensions: CodableVector3(x: 1.0, y: 0.75, z: 0.6))
        // 1.2 m by 0.6 m, more room than the table, 1.9 m up, far from everything.
        let wardrobe = RoomObject(category: "storage", transform: try transform(3.0, 0.95, 1.5), dimensions: CodableVector3(x: 1.2, y: 1.9, z: 0.6))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [wardrobe, table], capturedAt: date)
        // The check alone would pass the wardrobe's top: the aim keeps 0.5 to 2.2 m.
        XCTAssertEqual(MonitorPlacementCheck.check(position: CodableVector3(x: 3.0, y: 1.9, z: 1.5), statedHeightMeters: nil, geometry: geometry, vents: []).verdict, .fine)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.map(\.objectID), [table.id])
        XCTAssertEqual(spots.best?.objectID, table.id)
        XCTAssertEqual(spots.drawings.map(\.objectID), [table.id])
        XCTAssertEqual(MonitorPlacementSpots.highestTopMeters, 1.25)

        // Nor is it the marked spot when the only reachable top is by the bed.
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        let nightstand = RoomObject(category: "table", transform: try transform(0.9, 0.275, 4.25), dimensions: CodableVector3(x: 0.45, y: 0.55, z: 0.4))
        let bedroom = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [wardrobe, bed, nightstand], capturedAt: date)
        let fallback = MonitorPlacementSpots.find(geometry: bedroom, vents: [])
        XCTAssertTrue(fallback.patches.isEmpty)
        XCTAssertEqual(fallback.fallback?.objectID, nightstand.id)

        // A top right at 1.25 m still counts; one a little higher doesn't.
        let shelf = RoomObject(category: "shelf", transform: try transform(3.0, 0.625, 1.5), dimensions: CodableVector3(x: 0.8, y: 1.25, z: 0.4))
        let higher = RoomObject(category: "shelf", transform: try transform(1.0, 0.655, 3.0), dimensions: CodableVector3(x: 0.8, y: 1.31, z: 0.4))
        let shelves = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: try walls(), objects: [shelf, higher], capturedAt: date), vents: [])
        XCTAssertEqual(shelves.patches.map(\.objectID), [shelf.id])
    }

    /// One top breaks two rules by a few centimetres, another breaks one rule by half a metre: fewest rules wins,
    /// even though its shortfall is bigger, and on that top the point farthest from what it breaks.
    func testTheMarkedSpotBreaksTheFewestRulesBeforeItIsTheFarthest() throws {
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        // z 1.9 to 2.4: a point at z 0.95 is 0.95 m from it and 0.95 m from the door.
        let chair = RoomObject(category: "chair", transform: try transform(3.4, 0.45, 2.15), dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5))
        let between = RoomObject(category: "table", transform: try transform(3.4, 0.375, 0.95), dimensions: CodableVector3(x: 0.1, y: 0.75, z: 0.1))
        let nightstand = RoomObject(category: "table", transform: try transform(0.9, 0.275, 4.25), dimensions: CodableVector3(x: 0.45, y: 0.55, z: 0.4))
        var surfaces = try walls()
        surfaces.append(RoomSurface(kind: .door, transform: try transform(3.4, 1.0, 0), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0.05)))
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, objects: [bed, chair, between, nightstand], capturedAt: date)
        func judge(_ point: SIMD3<Float>) -> MonitorPlacementCheck {
            MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: [])
        }
        // The small table's points each break two rules, by less in all than any nightstand point breaks one.
        let twoRules = MonitorPlacementSpots.gridPoints(on: between).map { MonitorPlacementSpots.brokenRules(judge($0)) }
        let oneRule = MonitorPlacementSpots.gridPoints(on: nightstand).map { MonitorPlacementSpots.brokenRules(judge($0)) }
        XCTAssertTrue(twoRules.allSatisfy { $0.count == 2 })
        XCTAssertTrue(oneRule.allSatisfy { $0.count == 1 })
        XCTAssertLessThan(twoRules.map(\.shortfallMeters).max() ?? 9, oneRule.map(\.shortfallMeters).min() ?? 0)

        let fallback = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertEqual(fallback.objectID, nightstand.id)
        // Task 132: what it breaks is judged at the middle of its square, so the one rule it breaks is broken by a little
        // more than at the nightstand's farthest point.
        XCTAssertEqual(MonitorPlacementSpots.brokenRules(fallback.check).count, 1)
        XCTAssertGreaterThanOrEqual(MonitorPlacementSpots.brokenRules(fallback.check).shortfallMeters, (oneRule.map(\.shortfallMeters).min() ?? 0) - 1e-9)
    }

    /// Every floor point of a small room is within a metre of the bed in its middle. Task 132, review 1 (the
    /// coordinator's order): of the floor points that break the fewest rules, the marked spot has at least 10 cm from the
    /// walls and the bed, and of those it is the farthest from the bed: about 15 cm from two walls and 0.50 m from the
    /// bed. Before task 132 it was the corner, 5 cm from two walls and 0.64 m from the bed.
    func testTheFloorSpotHasTenCentimetresThenIsFarthestFromWhatItBreaks() throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: [
            RoomSurface(kind: .wall, transform: try transform(1, 1.25, 0), dimensions: CodableVector3(x: 2, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(1, 1.25, 2), dimensions: CodableVector3(x: 2, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(0, 1.25, 1).rotatedAboutWorldY(radians: .pi / 2), dimensions: CodableVector3(x: 2, y: 2.5, z: 0)),
            RoomSurface(kind: .wall, transform: try transform(2, 1.25, 1).rotatedAboutWorldY(radians: .pi / 2), dimensions: CodableVector3(x: 2, y: 2.5, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(1, 0, 1), dimensions: CodableVector3(x: 2, y: 2, z: 0)),
        ], objects: [
            RoomObject(category: "bed", transform: try transform(1, 0.3, 1), dimensions: CodableVector3(x: 1.0, y: 0.6, z: 1.0)),
        ], capturedAt: date)
        let floor = MonitorPlacementSpots.floorPoints(in: geometry).map(\.point)
        XCTAssertGreaterThan(floor.count, 100)
        let distances = floor.map { MonitorPlacementCheck.check(position: CodableVector3($0), statedHeightMeters: nil, geometry: geometry, vents: []).nearestSeatOrBedMeters ?? 0 }
        XCTAssertLessThan(distances.max() ?? 9, 1)
        let fallback = try XCTUnwrap(MonitorPlacementSpots.find(geometry: geometry, vents: []).fallback)
        XCTAssertNil(fallback.objectID)
        XCTAssertEqual(fallback.check.verdict, .advice([.fartherFromSeatOrBed, .raiseToHeadHeight]))
        // 15 cm from two walls, and 35 cm out from a corner of the bed both ways: 0.50 m from it.
        XCTAssertEqual(abs(fallback.position.x - 1), 0.85, accuracy: 1e-3)
        XCTAssertEqual(abs(fallback.position.z - 1), 0.85, accuracy: 1e-3)
        XCTAssertEqual(fallback.check.nearestSeatOrBedMeters ?? 0, (0.35 * 0.35 * 2).squareRoot(), accuracy: 1e-3)
        XCTAssertEqual(fallback.check.nearestSeatOrBedMeters ?? 0, 0.50, accuracy: 0.01)
    }

    /// Two tables pushed together, their scanned boxes overlapping 10 cm at nearly one height: each cell is green
    /// once, on the larger table.
    /// Task 104 (the owner's bathroom, build 97: the one patch was a vanity top, and 53 of its 120 cells lay over the
    /// sink basin, which the scan reports as a box of its own flush with the counter). Green over a basin floats over a
    /// hole: a sensor can't stand there. A made-up vanity: 0.9 m wide, 0.55 m deep, its top at 0.85 m, a sink set into
    /// its left half.
    func testNoGreenOverASinkSetIntoACounter() throws {
        let vanity = RoomObject(category: "storage", transform: try transform(2.0, 0.425, 2.25), dimensions: CodableVector3(x: 0.9, y: 0.85, z: 0.55))
        // x 1.55 to 2.05, its rim flush with the counter at 0.85 m.
        let sink = RoomObject(category: "sink", transform: try transform(1.8, 0.75, 2.25), dimensions: CodableVector3(x: 0.5, y: 0.2, z: 0.4))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [vanity, sink], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let patch = try XCTUnwrap(spots.best)
        XCTAssertEqual(patch.objectID, vanity.id)
        // Over the basin: a little under the counter's height lies inside the sink's box.
        func overTheBasin(_ point: SIMD3<Float>, _ box: RoomObject) -> Bool {
            MonitorPlacementCheck.distance(from: point - SIMD3(0, 0.01, 0), toBox: box.transform, size: box.dimensions.simd) == 0
        }
        for point in patch.points {
            XCTAssertFalse(overTheBasin(point, sink), "green over the basin at \(point)")
            XCTAssertEqual(point.y, 0.85, accuracy: 1e-4, "on the counter, at its height")
        }
        // Every cell of the counter around the basin is green (task 116: 5 cm in from the top's edge), and only those.
        let grid = try XCTUnwrap(TopGrid(vanity))
        let counter = (0..<grid.rows).flatMap { row in (0..<grid.columns).compactMap { column -> SIMD3<Float>? in
            let point = grid.point(column: column, row: row)
            return !overTheBasin(point, sink) && grid.isInFromTheEdge(column: column, row: row) ? point : nil
        } }
        XCTAssertLessThan(counter.count, MonitorPlacementSpots.gridPoints(on: vanity).count)
        XCTAssertEqual(spots.patches.flatMap(\.points).count, counter.count)
        XCTAssertGreaterThanOrEqual(patch.areaSquareMeters, 0.35 * 0.45 - 1e-3, "the counter beside the basin, 0.35 m by 0.45 m in from its edge, at least")
        // A stove top set into a counter is no place for a sensor either.
        let stove = RoomObject(category: "stove", transform: try transform(1.8, 0.75, 2.25), dimensions: CodableVector3(x: 0.5, y: 0.2, z: 0.4))
        let kitchen = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [vanity, stove], capturedAt: date)
        for point in try XCTUnwrap(MonitorPlacementSpots.find(geometry: kitchen, vents: []).best).points {
            XCTAssertFalse(overTheBasin(point, stove))
        }
    }

    /// Review S5 of task 104: the marker's check mark and the drawn green never disagree. The bottom of the basin of a
    /// made-up vanity passes every rule of the check (a level surface 0.65 m up), but no green is drawn there, so the
    /// marker shows no verdict; on the counter beside it, where green is drawn, it shows "Good spot".
    func testTheMarkerSaysGoodSpotOnlyWhereGreenIsDrawn() throws {
        let vanity = RoomObject(category: "storage", transform: try transform(2.0, 0.425, 2.25), dimensions: CodableVector3(x: 0.9, y: 0.85, z: 0.55))
        let sink = RoomObject(category: "sink", transform: try transform(1.8, 0.75, 2.25), dimensions: CodableVector3(x: 0.5, y: 0.2, z: 0.4))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [vanity, sink], capturedAt: date)
        let zones = MonitorPlacementZones(geometry: geometry, vents: [])
        let basin = SIMD3<Float>(1.8, 0.65, 2.25)
        XCTAssertEqual(MonitorPlacementCheck.check(position: CodableVector3(basin), statedHeightMeters: nil, geometry: geometry, vents: []).verdict,
                       .fine, "the basin's bottom passes the check itself")
        XCTAssertNil(zones.aim(at: basin), "no check mark in the sink")
        let counter = SIMD3<Float>(2.3, 0.85, 2.25)
        XCTAssertEqual(zones.aim(at: counter)?.look, .good, "on the drawn green")
        // A room with nothing drawn at all (no scan) judges as before.
        XCTAssertNil(MonitorPlacementZones(geometry: nil, vents: []).spots.fallback)
    }

    /// Task 104: a table with a chair pushed under it keeps its green: only what sits in a top (a sink, a stove) or
    /// is no top at all (a toilet, a bathtub) takes cells away, not what stands under it.
    func testAChairPushedUnderATableTakesNoGreenAway() throws {
        // x 0.5 to 3.5, the chair under its right end.
        let table = RoomObject(category: "table", transform: try transform(2.0, 0.375, 2.25), dimensions: CodableVector3(x: 3.0, y: 0.75, z: 0.8))
        let tucked = RoomObject(category: "chair", transform: try transform(3.2, 0.36, 2.4), dimensions: CodableVector3(x: 0.45, y: 0.72, z: 0.45))
        let alone = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table], capturedAt: date)
        let withTheChair = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table, tucked], capturedAt: date)
        let cells = MonitorPlacementSpots.find(geometry: alone, vents: []).patches.flatMap(\.points).count
        XCTAssertGreaterThan(cells, 0)
        // The chair's own metre takes the green away (the people rule), not the chair under the top as a surface.
        let check = { (point: SIMD3<Float>) in
            MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: withTheChair, vents: []).verdict == .fine
        }
        // Task 116: of the cells 5 cm in from the top's edge.
        let grid = try XCTUnwrap(TopGrid(table))
        let expected = (0..<grid.rows).flatMap { row in (0..<grid.columns).filter { grid.isInFromTheEdge(column: $0, row: row) }
            .map { grid.point(column: $0, row: row) } }.filter(check).count
        XCTAssertGreaterThan(expected, 0)
        XCTAssertEqual(MonitorPlacementSpots.find(geometry: withTheChair, vents: []).patches.flatMap(\.points).count, expected)
    }

    func testOverlappingTopsAtOneHeightDrawEachCellOnce() throws {
        // x 0.9 to 2.1, top at 0.75; and x 2.0 to 2.8, top at 0.76.
        let large = RoomObject(category: "table", transform: try transform(1.5, 0.375, 2.0), dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.8))
        let small = RoomObject(category: "table", transform: try transform(2.4, 0.38, 2.0), dimensions: CodableVector3(x: 0.8, y: 0.76, z: 0.8))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [small, large], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        let largePatch = try XCTUnwrap(spots.patches.first { $0.objectID == large.id })
        let smallPatch = try XCTUnwrap(spots.patches.first { $0.objectID == small.id })
        // Task 116: 5 cm in from each top's edge; the small one also gives the larger its cells up to x 2.1.
        XCTAssertEqual(largePatch.areaSquareMeters, 1.1 * 0.7, accuracy: 1e-4)
        XCTAssertEqual(smallPatch.areaSquareMeters, 0.65 * 0.7, accuracy: 1e-4)
        XCTAssertTrue(smallPatch.points.allSatisfy { $0.x > 2.1 })
        // A top 10 cm higher over the same spot is a different surface: both keep their cells.
        let raised = RoomObject(category: "table", transform: try transform(2.4, 0.425, 2.0), dimensions: CodableVector3(x: 0.8, y: 0.85, z: 0.8))
        let apart = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: try walls(), objects: [raised, large], capturedAt: date), vents: [])
        XCTAssertEqual(apart.patches.first { $0.objectID == raised.id }?.areaSquareMeters ?? 0, 0.7 * 0.7, accuracy: 1e-4)
    }

    /// One drawing per top: every rectangle of its patches as two triangles facing up, 2 cm above the top, the best
    /// patch's triangles stronger.
    func testEachTopIsOneMeshFacingUpJustAboveIt() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        let drawings = spots.drawings
        let tops = spots.patches.map(\.objectID).reduce(into: [UUID]()) { if !$0.contains($1) { $0.append($1) } }
        XCTAssertEqual(drawings.map(\.objectID), tops)
        for drawing in drawings {
            let patches = spots.patches.filter { $0.objectID == drawing.objectID }
            XCTAssertEqual(drawing.triangles.count, 3 * drawing.strong.count)
            XCTAssertEqual(drawing.strong.count, 2 * patches.reduce(0) { $0 + $1.rectangles.count })
            var area = 0.0
            for triangle in 0..<drawing.strong.count {
                let a = drawing.positions[Int(drawing.triangles[3 * triangle])]
                let b = drawing.positions[Int(drawing.triangles[3 * triangle + 1])]
                let c = drawing.positions[Int(drawing.triangles[3 * triangle + 2])]
                let normal = simd_cross(b - a, c - a)
                XCTAssertGreaterThan(normal.y, 0, "faces up")
                area += Double(simd_length(normal)) / 2
                XCTAssertEqual(a.y, (patches.first?.topY ?? 0) + MonitorPlacementSpots.drawingLiftMeters, accuracy: 1e-5)
            }
            XCTAssertEqual(area, patches.reduce(0) { $0 + $1.areaSquareMeters }, accuracy: 1e-4)
            XCTAssertEqual(drawing.strong.allSatisfy { $0 }, patches.contains(where: \.isBest))
        }
        // The marked spot is a drawing of its own, all strong.
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        let nightstand = RoomObject(category: "table", transform: try transform(0.9, 0.275, 4.25), dimensions: CodableVector3(x: 0.45, y: 0.55, z: 0.4))
        let marked = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: try walls(), objects: [bed, nightstand], capturedAt: date), vents: []).drawings
        XCTAssertEqual(marked.map(\.objectID), [nightstand.id])
        XCTAssertEqual(marked.first?.strong, [true, true])
        XCTAssertEqual(MonitorPlacementSpots.drawingLiftMeters, 0.02)
    }

    // MARK: - Task b96: the dashed outline

    /// The length of a loop of points, closed.
    private func loopLength(_ loop: [SIMD3<Float>]) -> Float {
        loop.indices.reduce(0) { $0 + simd_distance(loop[$1], loop[($1 + 1) % loop.count]) }
    }

    /// Each patch's outline follows its real edge on the top: the dresser's strip with its corner step is one loop of
    /// six corners, as long as the cells' perimeter, not the four of its box.
    func testAPatchOutlineIsItsCellsEdgeOnTheTop() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        let dresser = try XCTUnwrap(spots.patches.first { $0.objectID == room.dresser.id })
        XCTAssertEqual(dresser.outline.count, 1)
        let loop = try XCTUnwrap(dresser.outline.first)
        XCTAssertEqual(loop.count, 6)
        // The strip is 0.9 m by 20 cm (task 116: 5 cm in from the top's edge); the cell at its far end adds its two 5 cm
        // sides.
        XCTAssertEqual(loopLength(loop), 2 * (0.9 + 0.2) + 2 * 0.05, accuracy: 1e-4)
        for point in loop {
            XCTAssertEqual(point.y, dresser.topY, accuracy: 1e-5)
            XCTAssertTrue((0.5 - 1e-4...1.5 + 1e-4).contains(point.x))
            XCTAssertTrue((-1e-4...0.3 + 1e-4).contains(point.z))
        }
        // Every patch of the room: as long as the sides of its cells no other cell of it shares (5 cm cells here).
        for patch in spots.patches {
            let cell: Float = 0.05
            var sides = 0
            for point in patch.points {
                let neighbours = [SIMD3<Float>(cell, 0, 0), SIMD3(-cell, 0, 0), SIMD3(0, 0, cell), SIMD3(0, 0, -cell)]
                    .filter { step in patch.points.contains { simd_distance($0, point + step) < 1e-3 } }
                sides += 4 - neighbours.count
            }
            XCTAssertEqual(patch.outline.map(loopLength).reduce(0, +), Float(sides) * cell, accuracy: 1e-3)
        }
    }

    /// A whole turned table: its outline is the table's own four corners 5 cm in (task 116), turned with it.
    func testATurnedTablesOutlineIsItsFourCorners() throws {
        let turned = try transform(2.0, 0.375, 2.0).rotatedAboutWorldY(radians: 0.4)
        let table = RoomObject(category: "table", transform: turned, dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.8))
        let spots = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: try walls(), objects: [table], capturedAt: date), vents: [])
        let patch = try XCTUnwrap(spots.patches.first)
        XCTAssertEqual(patch.outline.count, 1)
        let loop = try XCTUnwrap(patch.outline.first)
        XCTAssertEqual(loop.count, 4)
        XCTAssertEqual(loopLength(loop), 2 * (1.1 + 0.7), accuracy: 1e-4)
        let matrix = turned.simdMatrix
        for (x, z) in [(-0.55, -0.35), (0.55, -0.35), (0.55, 0.35), (-0.55, 0.35)] as [(Float, Float)] {
            let corner4 = matrix * SIMD4<Float>(x, 0.375, z, 1)
            let corner = SIMD3(corner4.x, corner4.y, corner4.z)
            XCTAssertTrue(loop.contains { simd_distance($0, corner) < 1e-4 }, "\(corner)")
        }
    }

    /// One outline mesh per patch, then the marked spot's ring: a flat 2 cm ribbon facing up, just above the green,
    /// as long as the patch's outline, its dashes running along it with a whole number of them around each loop.
    func testEachPatchHasOneOutlineRibbonAndTheMarkedSpotARing() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        let outlines = spots.outlineDrawings
        XCTAssertEqual(outlines.count, spots.patches.count)
        XCTAssertEqual(outlines.filter(\.isBest).count, 1)
        for (outline, patch) in zip(outlines, spots.patches) {
            XCTAssertEqual(outline.objectID, patch.objectID)
            XCTAssertEqual(outline.isBest, patch.isBest)
            XCTAssertEqual(outline.lengthMeters, patch.outline.map(loopLength).reduce(0, +), accuracy: 1e-4)
            XCTAssertEqual(outline.positions.count, outline.textureCoordinates.count)
            XCTAssertEqual(outline.triangles.count % 3, 0)
            XCTAssertFalse(outline.triangles.isEmpty)
            var area: Float = 0
            for triangle in stride(from: 0, to: outline.triangles.count, by: 3) {
                let a = outline.positions[Int(outline.triangles[triangle])]
                let b = outline.positions[Int(outline.triangles[triangle + 1])]
                let c = outline.positions[Int(outline.triangles[triangle + 2])]
                let normal = simd_cross(b - a, c - a)
                XCTAssertGreaterThanOrEqual(normal.y, 0, "faces up")
                area += simd_length(normal) / 2
            }
            // A ribbon 2 cm wide along the whole edge (its mitred corners give and take the same).
            XCTAssertEqual(area, outline.lengthMeters * MonitorSpotOutline.widthMeters, accuracy: 0.002)
            for position in outline.positions {
                XCTAssertEqual(position.y, patch.topY + MonitorSpotOutline.liftMeters, accuracy: 1e-5)
            }
            // The dashes count along the edge: the texture's u is in dash periods, a whole number around each loop.
            let us = outline.textureCoordinates.map(\.x)
            XCTAssertEqual(us.min() ?? -1, 0, accuracy: 1e-5)
            let period = MonitorSpotOutline.dashMeters + MonitorSpotOutline.gapMeters
            XCTAssertEqual((us.max() ?? 0) * period, patch.outline.map(loopLength).max() ?? 0, accuracy: period / 2)
            XCTAssertEqual(us.max() ?? 0, (us.max() ?? 0).rounded(), accuracy: 1e-4)
            XCTAssertTrue(outline.textureCoordinates.allSatisfy { $0.y == 0 || $0.y == 1 })
        }
        // The marked spot: one ring 15 cm across, on its top, around the middle of its drawn square.
        let bed = RoomObject(category: "bed", transform: try transform(2.0, 0.3, 3.5), dimensions: CodableVector3(x: 1.6, y: 0.6, z: 2.0))
        let nightstand = RoomObject(category: "table", transform: try transform(0.9, 0.275, 4.25), dimensions: CodableVector3(x: 0.45, y: 0.55, z: 0.4))
        let marked = MonitorPlacementSpots.find(geometry: RoomGeometry(source: .fixture, surfaces: try walls(), objects: [bed, nightstand], capturedAt: date), vents: [])
        let fallback = try XCTUnwrap(marked.fallback)
        let rings = marked.outlineDrawings
        XCTAssertEqual(rings.count, 1)
        let ring = try XCTUnwrap(rings.first)
        XCTAssertEqual(ring.objectID, nightstand.id)
        XCTAssertTrue(ring.isBest)
        XCTAssertEqual(ring.lengthMeters, .pi * MonitorSpotOutline.ringDiameterMeters, accuracy: 0.005)
        let middle = fallback.rectangle.transform.position
        for position in ring.positions {
            let level = SIMD2(position.x - middle.x, position.z - middle.z)
            XCTAssertEqual(simd_length(level), MonitorSpotOutline.ringDiameterMeters / 2, accuracy: MonitorSpotOutline.widthMeters / 2 + 1e-3)
            XCTAssertEqual(position.y, 0.55 + MonitorSpotOutline.liftMeters, accuracy: 1e-5)
        }
        XCTAssertTrue(MonitorPlacementSpots.find(geometry: nil, vents: []).outlineDrawings.isEmpty)
    }

    // MARK: - The words

    func testTheNewLinesAreCalmShortAndMessages() {
        XCTAssertEqual(SensorSpotText.bestInRoom, "Best spot in this room")
        XCTAssertEqual(SensorSpotText.higher, "Put it on a table or shelf")
        XCTAssertEqual(SensorSpotText.lower, "A little lower")
        XCTAssertEqual(SensorSpotText.good, "Good spot")
        XCTAssertTrue(AppMessage.annotateSensorSpotGood.texts.contains(SensorSpotText.bestInRoom))
        XCTAssertTrue(AppMessage.annotateSensorSpotMove.texts.contains(SensorSpotText.higher))
        let banned = ["tracking", "frame", "coordinate", "relocalize", "features", "score", "point", "detector", "zone"]
        for text in SensorSpotText.allTexts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
            for word in banned { XCTAssertFalse(text.lowercased().contains(word), "\(word) in \(text)") }
        }
    }
}
