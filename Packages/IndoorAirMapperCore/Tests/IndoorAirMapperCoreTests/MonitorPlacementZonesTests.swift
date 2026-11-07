import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b89: the zones drawn in the camera while the CO2 sensor is placed, and the aim marker's verdict. The
/// picture and the check never disagree: a point lies in a zone exactly when the check gives that zone's advice.
final class MonitorPlacementZonesTests: XCTestCase {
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

    /// The check's made-up 4 m by 4 m bedroom, with a turned chair, a sofa, a table, an open doorway in the side
    /// wall and a supply with a size.
    private func bedroom() throws -> (RoomGeometry, [HVACAnnotation]) {
        let geometry = RoomGeometry(source: .fixture, surfaces: [
            RoomSurface(kind: .wall, transform: try transform(2, 1.25, 0), dimensions: CodableVector3(x: 4, y: 2.5, z: 0)),
            RoomSurface(kind: .floor, transform: try flat(2, 0, 2), dimensions: CodableVector3(x: 4, y: 4, z: 0)),
            RoomSurface(kind: .door, transform: try transform(0.8, 1.0, 0), dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0.05)),
            RoomSurface(kind: .window, transform: try transform(3, 1.5, 0), dimensions: CodableVector3(x: 1.0, y: 1.2, z: 0)),
            RoomSurface(kind: .opening, transform: try transform(4, 1.0, 1).rotatedAboutWorldY(radians: .pi / 2),
                        dimensions: CodableVector3(x: 0.8, y: 2.0, z: 0)),
        ], objects: [
            RoomObject(category: "bed", transform: try transform(1, 0.3, 3), dimensions: CodableVector3(x: 1.4, y: 0.6, z: 2.0)),
            RoomObject(category: " Chair ", transform: try transform(3.2, 0.45, 2.2).rotatedAboutWorldY(radians: 0.6),
                       dimensions: CodableVector3(x: 0.5, y: 0.9, z: 0.5)),
            RoomObject(category: "sofa", transform: try transform(2.6, 0.4, 3.6), dimensions: CodableVector3(x: 1.8, y: 0.8, z: 0.8)),
            RoomObject(category: "table", transform: try transform(3.2, 0.4, 1.4), dimensions: CodableVector3(x: 0.8, y: 0.8, z: 0.8)),
            RoomObject(category: "storage", transform: try transform(3.5, 0.5, 3.7), dimensions: CodableVector3(x: 0.8, y: 1.0, z: 0.5)),
        ], capturedAt: date)
        let supply = vent(.supply, at: try transform(2, 2.3, 3.95), width: 0.6, height: 0.2)
        let returnAir = vent(.returnAir, at: try transform(3.9, 2.2, 2))
        return (geometry, [supply, returnAir])
    }

    // MARK: - The zones

    func testOneZonePerSeatBedOpeningAndSupplyAndNothingElse() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        XCTAssertEqual(zones.zones.map(\.kind), [.people, .people, .people, .opening, .opening, .opening, .supplyVent])
        XCTAssertEqual(zones.zones.map(\.thing), [.bed, .chair, .sofa, .door, .window, .opening, .supplyVent])
        // Its ID is the thing's, so the camera can find the zone again.
        XCTAssertEqual(zones.zones[0].id, geometry.objects[0].id)
        XCTAssertEqual(zones.zones[3].id, geometry.surfaces[2].id)
        XCTAssertEqual(zones.zones[6].id, vents[0].id)
    }

    func testTheShapesAreTheBoxesTheCheckMeasuresGrownByItsMetre() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents).zones
        XCTAssertEqual(zones[0].shape, .grownBox(transform: geometry.objects[0].transform, size: SIMD3(1.4, 0.6, 2.0), reach: MonitorPlacementCheck.minimumFromPeopleMeters))
        // A door or window is flat in the check, whatever thickness the scan gave it.
        XCTAssertEqual(zones[3].shape, .grownBox(transform: geometry.surfaces[2].transform, size: SIMD3(0.9, 2.0, 0), reach: MonitorPlacementCheck.minimumFromOpeningsMeters))
        // A vent is measured from its centre less half its longer side.
        XCTAssertEqual(zones[6].shape, .grownBall(center: SIMD3(2, 2.3, 3.95), core: 0.3, reach: MonitorPlacementCheck.minimumFromSupplyMeters))
        XCTAssertEqual(zones[0].reach, 1.0)
        XCTAssertEqual(zones[6].outerRadius, 1.3, accuracy: 1e-9)
    }

    func testARoomWithNothingInItHasNoZones() {
        let zones = MonitorPlacementZones(geometry: nil, vents: [])
        XCTAssertTrue(zones.zones.isEmpty)
        XCTAssertNil(zones.band)
    }

    // MARK: - The head-height band

    func testTheBandRunsAlongEveryWallFromOnePointOneToTwoPointTwoAboveTheFloor() throws {
        let (geometry, vents) = try bedroom()
        let band = try XCTUnwrap(MonitorPlacementZones(geometry: geometry, vents: vents).band)
        XCTAssertEqual(band.floorY, 0, accuracy: 1e-5)
        XCTAssertEqual(band.lowY, 1.1, accuracy: 1e-6)
        XCTAssertEqual(band.highY, 2.2, accuracy: 1e-6)
        XCTAssertEqual(band.strips.count, 1)
        let strip = band.strips[0]
        XCTAssertEqual(strip.wallID, geometry.surfaces[0].id)
        XCTAssertEqual(strip.width, 4, accuracy: 1e-6)
        XCTAssertEqual(strip.height, 1.1, accuracy: 1e-6)
        XCTAssertEqual(strip.transform.position.x, 2, accuracy: 1e-6)
        XCTAssertEqual(strip.transform.position.y, 1.65, accuracy: 1e-6)
        XCTAssertEqual(strip.transform.position.z, 0, accuracy: 1e-6)
    }

    func testALowWallGetsTheBandOnlyAsHighAsItGoesAndATurnedWallKeepsItsTurn() throws {
        let turned = try transform(0, 1.0, 2).rotatedAboutWorldY(radians: .pi / 2)
        let geometry = RoomGeometry(source: .fixture, surfaces: [
            RoomSurface(kind: .floor, transform: try flat(2, 0.1, 2), dimensions: CodableVector3(x: 4, y: 4, z: 0)),
            RoomSurface(kind: .wall, transform: turned, dimensions: CodableVector3(x: 4, y: 2.0, z: 0)),
            // A wall that ends under the band has none.
            RoomSurface(kind: .wall, transform: try transform(2, 0.5, 4), dimensions: CodableVector3(x: 4, y: 1.0, z: 0)),
        ], capturedAt: date)
        let band = try XCTUnwrap(MonitorPlacementZones(geometry: geometry, vents: []).band)
        // The check's floor, read the same way.
        XCTAssertEqual(band.floorY, geometry.floorY)
        XCTAssertEqual(band.floorY, 0.1, accuracy: 1e-6)
        let floorY = try XCTUnwrap(geometry.floorY)
        XCTAssertEqual(band.lowY, floorY + 1.1, accuracy: 1e-6)
        XCTAssertEqual(band.strips.count, 1)
        let strip = band.strips[0]
        XCTAssertEqual(strip.wallID, geometry.surfaces[1].id)
        XCTAssertEqual(strip.transform.position.y, (band.lowY + min(band.highY, 2.0)) / 2, accuracy: 1e-5)
        XCTAssertEqual(strip.height, min(band.highY, 2.0) - band.lowY, accuracy: 1e-5)
        // The strip faces the way its wall faces.
        let wallNormal = geometry.surfaces[1].worldNormal
        let stripNormal = RoomSurface(kind: .wall, transform: strip.transform, dimensions: CodableVector3(x: 1, y: 1, z: 0)).worldNormal
        XCTAssertEqual(simd_dot(wallNormal, stripNormal), 1, accuracy: 1e-5)
    }

    func testNoFloorAndNoWallsMeansNoBand() throws {
        let geometry = RoomGeometry(source: .fixture, objects: [
            RoomObject(category: "bed", transform: try transform(1, 0.3, 3), dimensions: CodableVector3(x: 1.4, y: 0.6, z: 2.0)),
        ], capturedAt: date)
        XCTAssertNil(MonitorPlacementZones(geometry: geometry, vents: []).band)
    }

    // MARK: - The picture and the check agree

    /// Every point of a grid through the room and a little beyond: in a zone of a kind exactly when the check
    /// gives that kind's advice, and in the band exactly when the check says nothing about height.
    func testEveryPointIsInAZoneExactlyWhenTheCheckGivesItsAdvice() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        let band = try XCTUnwrap(zones.band)
        var counted: [MonitorPlacementZone.Kind: Int] = [:]
        var checked = 0
        for xi in stride(from: -1.0, through: 5.0, by: 0.17) {
            for yi in stride(from: -0.2, through: 3.0, by: 0.13) {
                for zi in stride(from: -1.0, through: 5.0, by: 0.19) {
                    let point = SIMD3<Float>(Float(xi), Float(yi), Float(zi))
                    let check = MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: vents)
                    let advice = Self.advice(of: check)
                    checked += 1
                    for kind in MonitorPlacementZone.Kind.allCases {
                        let inZone = zones.zones.contains { $0.kind == kind && $0.contains(point) }
                        let advised = advice.contains(Self.advice(for: kind))
                        XCTAssertEqual(inZone, advised, "\(kind) at \(point)")
                        if inZone { counted[kind, default: 0] += 1 }
                    }
                    let inBand = band.contains(y: point.y)
                    let heightAdvised = advice.contains(.raiseToHeadHeight) || advice.contains(.lowerToHeadHeight)
                    XCTAssertEqual(inBand, !heightAdvised, "band at \(point)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 10_000)
        for kind in MonitorPlacementZone.Kind.allCases {
            XCTAssertGreaterThan(counted[kind, default: 0], 20, "the grid reaches into the \(kind) zones")
        }
    }

    private static func advice(of check: MonitorPlacementCheck) -> [MonitorPlacementCheck.Advice] {
        switch check.verdict {
        case .fine: return []
        case .advice(let advice): return advice
        case .notPlaced, .unknown: return []
        }
    }

    private static func advice(for kind: MonitorPlacementZone.Kind) -> MonitorPlacementCheck.Advice {
        switch kind {
        case .people: return .fartherFromSeatOrBed
        case .opening: return .fartherFromWindowOrDoor
        case .supplyVent: return .fartherFromSupplyVent
        }
    }

    // MARK: - The aim

    func testAGoodSpotIsAGreenCheckmarkAndNothingIsStrong() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        // At head height, more than a metre from the bed, the chair, the door, the window and the supply.
        let point = SIMD3<Float>(2.0, 1.5, 1.2)
        let aim = try XCTUnwrap(zones.aim(at: point))
        XCTAssertEqual(aim.check, MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: vents))
        XCTAssertEqual(aim.check.verdict, .fine)
        XCTAssertEqual(aim.look, .good)
        XCTAssertTrue(aim.isGood)
        XCTAssertEqual(aim.symbol, "checkmark")
        XCTAssertEqual(aim.line, "Good spot, place it here")
        XCTAssertNil(aim.strongZoneID)
        XCTAssertFalse(aim.bandIsStrong)
        // A step to the side changes the distances, not the marker: the screen doesn't redraw for it.
        let beside = try XCTUnwrap(zones.aim(at: point + SIMD3(0.05, 0, 0)))
        XCTAssertNotEqual(beside, aim)
        XCTAssertTrue(beside.showsTheSame(as: aim))
        XCTAssertFalse(beside.showsTheSame(as: nil))
        XCTAssertFalse(try XCTUnwrap(zones.aim(at: SIMD3(1.6, 2.4, 2.1))).showsTheSame(as: aim))
    }

    func testBesideTheBedTheBedZoneIsStrongAndTheMarkerShowsABed() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        // Low and beside the bed: people come first, as in the check.
        let aim = try XCTUnwrap(zones.aim(at: SIMD3(1.0, 0.6, 1.7)))
        XCTAssertEqual(aim.check.verdict, .advice([.fartherFromSeatOrBed, .raiseToHeadHeight]))
        XCTAssertEqual(aim.look, .advice(.fartherFromSeatOrBed))
        XCTAssertFalse(aim.isGood)
        XCTAssertEqual(aim.strongZoneID, geometry.objects[0].id)
        XCTAssertFalse(aim.bandIsStrong)
        XCTAssertEqual(aim.symbol, "bed.double.fill")
        XCTAssertEqual(aim.line, "A bit farther from the bed")
    }

    func testTheNearestSeatIsTheStrongOneWhenTwoReach() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        // At head height between the chair and the sofa, nearer the chair.
        let point = SIMD3<Float>(3.3, 1.4, 2.6)
        let aim = try XCTUnwrap(zones.aim(at: point))
        XCTAssertEqual(aim.look, .advice(.fartherFromSeatOrBed))
        let chair = try XCTUnwrap(zones.zones.first { $0.thing == .chair })
        let sofa = try XCTUnwrap(zones.zones.first { $0.thing == .sofa })
        XCTAssertTrue(sofa.contains(point))
        XCTAssertLessThan(chair.distance(to: point), sofa.distance(to: point))
        XCTAssertEqual(aim.strongZoneID, chair.id)
        XCTAssertEqual(aim.symbol, "chair.fill")
        XCTAssertEqual(aim.line, "A bit farther from the chair")
    }

    func testTooHighMakesTheBandStrongWithAnArrowDown() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        let high = try XCTUnwrap(zones.aim(at: SIMD3(1.6, 2.4, 2.1)))
        XCTAssertEqual(high.look, .advice(.lowerToHeadHeight))
        XCTAssertTrue(high.bandIsStrong)
        XCTAssertNil(high.strongZoneID)
        XCTAssertEqual(high.symbol, "arrow.down")
        XCTAssertEqual(high.line, "A little lower")
        let low = try XCTUnwrap(zones.aim(at: SIMD3(2.1, 0.8, 1.0)))
        XCTAssertEqual(low.look, .advice(.raiseToHeadHeight))
        XCTAssertEqual(low.symbol, "arrow.up")
        XCTAssertEqual(low.line, "A little higher")
    }

    func testWindowsDoorsOpeningsAndSuppliesHaveTheirOwnSymbols() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        let window = try XCTUnwrap(zones.aim(at: SIMD3(3, 1.5, 0.4)))
        XCTAssertEqual(window.look, .advice(.fartherFromWindowOrDoor))
        XCTAssertEqual(window.strongZoneID, geometry.surfaces[3].id)
        XCTAssertEqual(window.symbol, "window.vertical.closed")
        XCTAssertEqual(window.line, "Farther from the window")
        let door = try XCTUnwrap(zones.aim(at: SIMD3(0.8, 1.5, 0.5)))
        XCTAssertEqual(door.strongZoneID, geometry.surfaces[2].id)
        XCTAssertEqual(door.symbol, "door.left.hand.open")
        XCTAssertEqual(door.line, "Farther from the door")
        let opening = try XCTUnwrap(zones.aim(at: SIMD3(3.5, 1.5, 0.9)))
        XCTAssertEqual(opening.strongZoneID, geometry.surfaces[4].id)
        XCTAssertEqual(opening.symbol, "door.left.hand.open")
        XCTAssertEqual(opening.line, "Farther from the opening")
        let supply = try XCTUnwrap(zones.aim(at: SIMD3(1.6, 1.5, 3.6)))
        XCTAssertEqual(supply.check.verdict, .advice([.fartherFromSeatOrBed, .fartherFromSupplyVent]))
        let onlySupply = try XCTUnwrap(zones.aim(at: SIMD3(2.0, 2.1, 3.2)))
        XCTAssertEqual(onlySupply.look, .advice(.fartherFromSupplyVent))
        XCTAssertEqual(onlySupply.strongZoneID, vents[0].id)
        XCTAssertEqual(onlySupply.symbol, "wind")
        XCTAssertEqual(onlySupply.line, "Farther from the vent")
    }

    func testNoAimNoVerdict() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        XCTAssertNil(zones.aim(at: nil))
        XCTAssertNil(zones.aim(at: SIMD3(.nan, 1, 1)))
    }

    func testARoomWithoutAFloorJudgesNoHeight() throws {
        let geometry = RoomGeometry(source: .fixture, objects: [
            RoomObject(category: "bed", transform: try transform(1, 0.3, 3), dimensions: CodableVector3(x: 1.4, y: 0.6, z: 2.0)),
        ], capturedAt: date)
        let aim = try XCTUnwrap(MonitorPlacementZones(geometry: geometry, vents: []).aim(at: SIMD3(3, 0.1, 0)))
        XCTAssertEqual(aim.look, .good)
    }

    // MARK: - The words

    func testTheLineUnderTheMarkerIsShortCalmAndAMessage() {
        // The owner: "well there can be text like place here!! or there or how bout moving it".
        XCTAssertEqual(SensorSpotText.line(for: .advice(.fartherFromSeatOrBed), thing: .sofa), "A bit farther from the sofa")
        // Fix round 1: the good line is information; a nudge to move is worth knowing, as the same advice is on
        // the CO2 page (`roomCO2SensorPlacement`).
        XCTAssertEqual(AppMessage.annotateSensorSpotGood.kind, .information)
        XCTAssertEqual(AppMessage.annotateSensorSpotMove.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.annotateSensorSpotMove.kind, AppMessage.roomCO2SensorPlacement.kind)
        XCTAssertEqual(AppMessage.annotateSensorSpotGood.place, .annotationScreen)
        XCTAssertEqual(AppMessage.annotateSensorSpotMove.place, .annotationScreen)
        XCTAssertEqual(AppMessage.annotateSensorSpotGood.texts, [SensorSpotText.good])
        XCTAssertEqual(AppMessage.annotateSensorSpotMove.texts, SensorSpotText.moveTexts)
        XCTAssertEqual([SensorSpotText.good] + SensorSpotText.moveTexts, SensorSpotText.allTexts)
        XCTAssertEqual(SensorSpotText.allTexts.count, Set(SensorSpotText.allTexts).count)
        for text in SensorSpotText.allTexts {
            XCTAssertLessThanOrEqual(text.split(separator: " ").count, 6, text)
            XCTAssertFalse(text.contains("!"), text)
            XCTAssertFalse(text.contains("."), text)
        }
    }

    func testAnAimSaysItsKind() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        XCTAssertEqual(try XCTUnwrap(zones.aim(at: SIMD3(2.0, 1.5, 1.2))).messageKind, AppMessage.annotateSensorSpotGood.kind)
        XCTAssertEqual(try XCTUnwrap(zones.aim(at: SIMD3(1.0, 0.6, 1.7))).messageKind, AppMessage.annotateSensorSpotMove.kind)
    }

    // MARK: - What is drawn (fix round 1)

    /// The drawn rounded box or ball, read from its drawn sizes alone: inside when nearer than the corner radius
    /// to the box left after taking the radius off every side.
    private static func insideTheDrawing(_ zone: MonitorPlacementZone, _ point: SIMD3<Float>) -> Bool {
        switch zone.drawing {
        case .roundedBox(let transform, let size, let cornerRadius):
            let core = size - SIMD3(repeating: cornerRadius * 2)
            let local4 = transform.simdMatrix.inverse * SIMD4<Float>(point, 1)
            let local = SIMD3<Float>(local4.x, local4.y, local4.z)
            let outside = simd_max(abs(local) - core / 2, SIMD3<Float>(repeating: 0))
            return simd_length(outside) < cornerRadius
        case .sphere(let center, let radius):
            return simd_distance(point, center) < radius
        }
    }

    func testTheDrawnSizesAreTheZoneGrownByItsReach() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents).zones
        try Self.assertBox(zones[0].drawing, transform: geometry.objects[0].transform, size: SIMD3(3.4, 2.6, 4.0), cornerRadius: 1)
        // A door is flat in the check: its drawing is 2 m thick, all of it the rounding.
        try Self.assertBox(zones[3].drawing, transform: geometry.surfaces[2].transform, size: SIMD3(2.9, 4.0, 2.0), cornerRadius: 1)
        guard case .sphere(let center, let radius) = zones[6].drawing else { return XCTFail("a vent is a ball") }
        XCTAssertEqual(center, SIMD3(2, 2.3, 3.95))
        XCTAssertEqual(radius, 1.3, accuracy: 1e-6)
    }

    private static func assertBox(_ drawing: MonitorPlacementZone.Drawing, transform: SpatialTransform, size: SIMD3<Float>, cornerRadius: Float,
                                  line: UInt = #line) throws {
        guard case .roundedBox(let drawnTransform, let drawnSize, let drawnRadius) = drawing else {
            return XCTFail("a box is drawn as a rounded box", line: line)
        }
        XCTAssertEqual(drawnTransform, transform, line: line)
        XCTAssertLessThan(simd_length(drawnSize - size), 1e-5, "\(drawnSize)", line: line)
        XCTAssertEqual(drawnRadius, cornerRadius, accuracy: 1e-6, line: line)
    }

    /// The drawing and the check agree everywhere, not only the zone's own measure: a drawn edge in the wrong place
    /// fails here even though the check's distance is right.
    func testEveryPointIsInsideTheDrawingExactlyWhenTheCheckCountsIt() throws {
        let (geometry, vents) = try bedroom()
        let zones = MonitorPlacementZones(geometry: geometry, vents: vents)
        var inside = 0
        var disagreements = 0
        for xi in stride(from: -1.0, through: 5.0, by: 0.23) {
            for yi in stride(from: -0.2, through: 3.0, by: 0.17) {
                for zi in stride(from: -1.0, through: 5.0, by: 0.21) {
                    let point = SIMD3<Float>(Float(xi), Float(yi), Float(zi))
                    for zone in zones.zones {
                        let drawn = Self.insideTheDrawing(zone, point)
                        // Points right on the edge may round either way in Float.
                        guard abs(zone.distance(to: point) - zone.reach) > 1e-4 else { continue }
                        if drawn != zone.contains(point) { disagreements += 1 }
                        if drawn { inside += 1 }
                    }
                }
            }
        }
        XCTAssertEqual(disagreements, 0)
        XCTAssertGreaterThan(inside, 500)
    }

    // MARK: - The line spoken to VoiceOver (fix round 1)

    func testAChangedLineIsSpokenAtMostOnceASecondAndTheLastOneIsNotLost() {
        var pacing = SpokenLinePacing()
        XCTAssertEqual(pacing.wait(before: "Good spot, place it here", at: 10), 0)
        pacing.spoke("Good spot, place it here", at: 10)
        // The same line again: nothing to say.
        XCTAssertNil(pacing.wait(before: "Good spot, place it here", at: 10.5))
        // A new line within the second waits for the rest of it.
        XCTAssertEqual(try XCTUnwrap(pacing.wait(before: "A little higher", at: 10.4)), 0.6, accuracy: 1e-9)
        XCTAssertEqual(pacing.wait(before: "A little higher", at: 11.2), 0)
        pacing.spoke("A little higher", at: 11.2)
        // No point to judge: nothing is spoken, and the next line is new again.
        XCTAssertNil(pacing.wait(before: nil, at: 13))
        pacing.spoke(nil, at: 13)
        XCTAssertEqual(pacing.wait(before: "A little higher", at: 15), 0)
        XCTAssertEqual(SpokenLinePacing.minimumSeconds, 1)
    }
}
