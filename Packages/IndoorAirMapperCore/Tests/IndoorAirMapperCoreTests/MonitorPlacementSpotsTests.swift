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
        // The 25 cm strip by the wall, and two cells at its far corner where the chair's metre ends sooner.
        XCTAssertEqual(dresser.areaSquareMeters, 1.0 * 0.25 + 2 * 0.05 * 0.05, accuracy: 1e-4)
        XCTAssertTrue(dresser.points.allSatisfy { $0.z < 0.3 })
        // One best patch: the one with the most room.
        XCTAssertEqual(spots.patches.filter(\.isBest).count, 1)
        let best = try XCTUnwrap(spots.best)
        XCTAssertEqual(best.areaSquareMeters, spots.patches.map(\.areaSquareMeters).max() ?? 0, accuracy: 1e-9)
    }

    /// Every grid point of every top: in a patch exactly when the check passes it. The green and the check agree.
    func testEveryPointOfATopIsInAPatchExactlyWhenTheCheckPassesIt() throws {
        let room = try bedroom()
        let spots = MonitorPlacementSpots.find(geometry: room.geometry, vents: room.vents)
        let inPatches = spots.patches.flatMap(\.points)
        for top in [room.nightstand, room.desk, room.dresser] {
            let points = MonitorPlacementSpots.gridPoints(on: top)
            XCTAssertGreaterThan(points.count, 20)
            for point in points {
                let passes = check(point, room).verdict == .fine
                let drawn = inPatches.contains { simd_distance($0, point) < 1e-4 }
                XCTAssertEqual(drawn, passes, "\(top.category) at \(point)")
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
        // The dresser's strip is one rectangle 1 m along the wall and 25 cm deep, and its corner one more.
        let dresser = try XCTUnwrap(spots.patches.first { $0.objectID == room.dresser.id })
        XCTAssertEqual(dresser.rectangles.count, 2)
        XCTAssertEqual(dresser.rectangles[0].width, 1.0, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[0].depth, 0.25, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[0].transform.position.z, 0.125, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[1].width, 0.1, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[1].depth, 0.05, accuracy: 1e-4)
        XCTAssertEqual(dresser.rectangles[1].transform.position.x, 1.45, accuracy: 1e-4)
    }

    func testATurnedTableKeepsItsTurnAndTheLargerPatchIsTheBest() throws {
        let turned = try transform(2.0, 0.375, 2.0).rotatedAboutWorldY(radians: 0.4)
        let table = RoomObject(category: "table", transform: turned, dimensions: CodableVector3(x: 1.2, y: 0.75, z: 0.8))
        let side = RoomObject(category: "Table ", transform: try transform(3.5, 0.35, 2.5), dimensions: CodableVector3(x: 0.4, y: 0.7, z: 0.4))
        let geometry = RoomGeometry(source: .fixture, surfaces: try walls(), objects: [side, table], capturedAt: date)
        let spots = MonitorPlacementSpots.find(geometry: geometry, vents: [])
        XCTAssertEqual(spots.patches.count, 2)
        let big = try XCTUnwrap(spots.patches.first { $0.objectID == table.id })
        XCTAssertEqual(big.areaSquareMeters, 1.2 * 0.8, accuracy: 1e-4)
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
        XCTAssertEqual(fallback.position.x, 0.675 + 0.025, accuracy: 1e-4)
        let gridPoints = MonitorPlacementSpots.gridPoints(on: nightstand)
        let farthest = gridPoints.map { MonitorPlacementCheck.check(position: CodableVector3($0), statedHeightMeters: nil, geometry: geometry, vents: []).nearestSeatOrBedMeters ?? 0 }.max() ?? 0
        XCTAssertEqual(fallback.check.nearestSeatOrBedMeters ?? 0, farthest, accuracy: 1e-6)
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

    // MARK: - The words

    func testTheNewLinesAreCalmShortAndMessages() {
        XCTAssertEqual(SensorSpotText.bestInRoom, "Best spot in this room")
        XCTAssertEqual(SensorSpotText.higher, "Put it on a table or shelf")
        XCTAssertEqual(SensorSpotText.lower, "A little lower")
        XCTAssertEqual(SensorSpotText.good, "Good spot, place it here")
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
