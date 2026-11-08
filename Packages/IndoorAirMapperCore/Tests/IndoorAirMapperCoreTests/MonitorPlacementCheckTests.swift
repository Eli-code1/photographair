import XCTest
@testable import IndoorAirMapperCore

/// Where the CO2 monitor sits: on a table or shelf top up to the 2.2 m wall spot (task b91), a metre clear of
/// seats and beds, away from windows, doors and supply vents. A made-up 4 m by 4 m bedroom.
final class MonitorPlacementCheckTests: XCTestCase {
    private func transform(_ x: Float, _ y: Float, _ z: Float) throws -> SpatialTransform {
        try SpatialTransform(translation: SIMD3(x, y, z))
    }

    /// Walls 2.5 m high with the floor at 0, a bed against the far wall (x 0.3 to 1.7, z 2 to 4, 0.6 m high),
    /// a door and a window in the near wall, a supply high in the far wall and a return high in the side wall.
    private func bedroom() throws -> (RoomGeometry, [HVACAnnotation]) {
        let geometry = RoomGeometry(source: .fixture, surfaces: [
            RoomSurface(kind: .wall, transform: try transform(2, 1.25, 0), dimensions: CodableVector3(x: 4, y: 2.5, z: 0)),
            RoomSurface(kind: .door, transform: try transform(0.8, 1.0, 0), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0)),
            RoomSurface(kind: .window, transform: try transform(3, 1.5, 0), dimensions: CodableVector3(x: 1.0, y: 1.2, z: 0)),
        ], objects: [
            RoomObject(category: "bed", transform: try transform(1, 0.3, 3), dimensions: CodableVector3(x: 1.4, y: 0.6, z: 2.0)),
            RoomObject(category: "storage", transform: try transform(3.5, 0.5, 3.7), dimensions: CodableVector3(x: 0.8, y: 1.0, z: 0.5)),
        ], capturedAt: Date(timeIntervalSince1970: 0))
        let date = Date(timeIntervalSince1970: 0)
        let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        let supply = HVACAnnotation(type: .supply, transform: try transform(2, 2.3, 3.95), detectionMethod: .manual, userConfirmed: true,
                                    createdAt: date, updatedAt: date, provenance: provenance)
        let returnAir = HVACAnnotation(type: .returnAir, transform: try transform(3.9, 2.2, 2), detectionMethod: .manual, userConfirmed: true,
                                       createdAt: date, updatedAt: date, provenance: provenance)
        return (geometry, [supply, returnAir])
    }

    func testAMonitorBesideTheBedIsTooCloseToPeople() throws {
        let (geometry, vents) = try bedroom()
        let check = MonitorPlacementCheck.check(position: CodableVector3(x: 1.0, y: 0.6, z: 1.7), statedHeightMeters: nil,
                                                geometry: geometry, vents: vents)
        XCTAssertEqual(try XCTUnwrap(check.nearestSeatOrBedMeters), 0.3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(check.heightAboveFloorMeters), 0.6, accuracy: 0.001)
        XCTAssertTrue(check.monitorNearPeople)
        // Task b91: 0.6 m is a nightstand's top, high enough.
        XCTAssertEqual(check.verdict, .advice([.fartherFromSeatOrBed]))
    }

    /// Task b91: a table top counts. 0.5 m and 2.2 m pass; 0.45 m (a low shelf) and 2.25 m don't.
    func testATableTopIsHighEnoughAndTheFloorAndLowShelvesAreNot() throws {
        let (geometry, vents) = try bedroom()
        func verdict(atHeight y: Float) -> MonitorPlacementCheck.Verdict {
            MonitorPlacementCheck.check(position: CodableVector3(x: 3.7, y: y, z: 2.5), statedHeightMeters: nil, geometry: geometry, vents: vents).verdict
        }
        XCTAssertEqual(MonitorPlacementCheck.headHeightMeters, 0.5...2.2)
        XCTAssertEqual(verdict(atHeight: 0.5), .fine)
        XCTAssertEqual(verdict(atHeight: 0.75), .fine)
        XCTAssertEqual(verdict(atHeight: 2.2), .fine)
        XCTAssertEqual(verdict(atHeight: 0.45), .advice([.raiseToHeadHeight]))
        XCTAssertEqual(verdict(atHeight: 0), .advice([.raiseToHeadHeight]))
        XCTAssertEqual(verdict(atHeight: 2.25), .advice([.lowerToHeadHeight]))
        // A stated height is judged the same way.
        let stated = MonitorPlacementCheck.check(position: CodableVector3(x: 3.7, y: 9, z: 2.5), statedHeightMeters: 0.45, geometry: nil, vents: [])
        XCTAssertEqual(stated.verdict, .advice([.raiseToHeadHeight]))
    }

    /// Task b91 changes only the height range and the texts: a check saved by build 84 decodes as before, and a
    /// check is written with the same keys and the same advice names.
    func testACheckSavedBeforeStillDecodesAndIsWrittenTheSameWay() throws {
        let saved = Data("""
        {"heightAboveFloorMeters":0.6,"nearestSeatOrBedMeters":0.3,"nearestWindowOrDoorMeters":1.7,
         "verdict":{"advice":{"_0":["fartherFromSeatOrBed","raiseToHeadHeight"]}},"monitorNearPeople":true}
        """.utf8)
        let check = try JSONDecoder().decode(MonitorPlacementCheck.self, from: saved)
        XCTAssertEqual(check.verdict, .advice([.fartherFromSeatOrBed, .raiseToHeadHeight]))
        XCTAssertEqual(check.heightAboveFloorMeters, 0.6)
        XCTAssertEqual(check.nearestSeatOrBedMeters, 0.3)
        XCTAssertEqual(check.nearestWindowOrDoorMeters, 1.7)
        XCTAssertNil(check.nearestSupplyVentMeters)
        XCTAssertTrue(check.monitorNearPeople)
        let fine = try JSONDecoder().decode(MonitorPlacementCheck.self, from: Data(#"{"verdict":{"fine":{}},"monitorNearPeople":false}"#.utf8))
        XCTAssertEqual(fine.verdict, .fine)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(check)) as? [String: Any]
        XCTAssertEqual(Set(written?.keys.map { $0 } ?? []), ["heightAboveFloorMeters", "nearestSeatOrBedMeters", "nearestWindowOrDoorMeters", "verdict", "monitorNearPeople"])
        XCTAssertEqual(try JSONDecoder().decode(MonitorPlacementCheck.self, from: JSONEncoder().encode(check)), check)
        XCTAssertEqual(MonitorPlacementCheck.Advice.allCases.map(\.rawValue),
                       ["fartherFromSeatOrBed", "raiseToHeadHeight", "lowerToHeadHeight", "fartherFromWindowOrDoor", "fartherFromSupplyVent", "unknown"])
    }

    func testAMonitorOnAWallTwoMetresFromTheBedIsFine() throws {
        let (geometry, vents) = try bedroom()
        let check = MonitorPlacementCheck.check(position: CodableVector3(x: 3.7, y: 1.5, z: 2.5), statedHeightMeters: nil,
                                                geometry: geometry, vents: vents)
        XCTAssertEqual(try XCTUnwrap(check.nearestSeatOrBedMeters), (4.0 + 0.81).squareRoot(), accuracy: 0.001)
        // The window's nearest edge is 0.2 m to the side and 2.5 m out.
        XCTAssertEqual(try XCTUnwrap(check.nearestWindowOrDoorMeters), (0.2 * 0.2 + 2.5 * 2.5).squareRoot(), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(check.nearestSupplyVentMeters), (1.7 * 1.7 + 0.8 * 0.8 + 1.45 * 1.45).squareRoot(), accuracy: 0.001)
        XCTAssertFalse(check.monitorNearPeople)
        XCTAssertEqual(check.verdict, .fine)
    }

    func testWindowsDoorsAndSupplyVentsAreKeptAMetreAway() throws {
        let (geometry, vents) = try bedroom()
        let byTheWindow = MonitorPlacementCheck.check(position: CodableVector3(x: 3, y: 1.5, z: 0.4), statedHeightMeters: nil, geometry: geometry, vents: vents)
        XCTAssertEqual(byTheWindow.verdict, .advice([.fartherFromWindowOrDoor]))
        let byTheSupply = MonitorPlacementCheck.check(position: CodableVector3(x: 2.5, y: 1.8, z: 3.7), statedHeightMeters: nil, geometry: geometry, vents: vents)
        XCTAssertEqual(byTheSupply.verdict, .advice([.fartherFromSupplyVent]))
        // A return isn't a supply: air leaving the room is room air.
        let byTheReturn = MonitorPlacementCheck.check(position: CodableVector3(x: 3.6, y: 2.0, z: 2), statedHeightMeters: nil, geometry: geometry, vents: vents)
        XCTAssertEqual(byTheReturn.verdict, .fine)
    }

    func testTooHighIsSaid() throws {
        let (geometry, vents) = try bedroom()
        let check = MonitorPlacementCheck.check(position: CodableVector3(x: 3.7, y: 2.4, z: 2.5), statedHeightMeters: nil, geometry: geometry, vents: vents)
        XCTAssertEqual(check.verdict, .advice([.lowerToHeadHeight]))
    }

    func testAMonitorNotPlacedHasNoVerdictButItsStatedHeightCounts() {
        let unplaced = MonitorPlacementCheck.check(position: nil, statedHeightMeters: 0.7, geometry: nil, vents: [])
        XCTAssertEqual(unplaced.verdict, .notPlaced)
        XCTAssertEqual(unplaced.heightAboveFloorMeters, 0.7)
        XCTAssertNil(unplaced.nearestSeatOrBedMeters)
        XCTAssertFalse(unplaced.monitorNearPeople)
    }

    /// A box turned a quarter turn: the distance is to the turned box, not its unturned outline.
    func testATurnedBedCountsAsTurned() throws {
        let turned = try SpatialTransform(translation: SIMD3(2, 0.3, 2)).rotatedAboutWorldY(radians: .pi / 2)
        let geometry = RoomGeometry(source: .fixture, surfaces: [
            RoomSurface(kind: .wall, transform: try transform(2, 1.25, 0), dimensions: CodableVector3(x: 4, y: 2.5, z: 0)),
        ], objects: [RoomObject(category: "sofa", transform: turned, dimensions: CodableVector3(x: 2.0, y: 0.6, z: 0.8))], capturedAt: Date(timeIntervalSince1970: 0))
        // Turned, the sofa runs along z from 1 to 3 and along x from 1.6 to 2.4.
        let check = MonitorPlacementCheck.check(position: CodableVector3(x: 3.4, y: 0.3, z: 2), statedHeightMeters: nil, geometry: geometry, vents: [])
        XCTAssertEqual(try XCTUnwrap(check.nearestSeatOrBedMeters), 1.0, accuracy: 0.001)
    }
}
