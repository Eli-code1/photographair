import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 34. Air from a floor register under a desk rises to the underside of the top, spreads under it, and
/// leaves through the sides that are open, never through a side closed by a wall. From there the general
/// drift carries it through the room, and every return and exhaust it can reach gets its share.
final class OpenSideAndOutletShareTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()
    private static let height: Float = 2.5

    // MARK: A room shaped like the owner's

    // Seen from above: the main room spans x -3...2.2 and z 0...3.9. The alcove spans x 0.3...2.2 and z -1.2...0,
    // closed at the back (z -1.2), at the left (x 0.3), and at the right (x 2.2, the main room's right wall),
    // open to the main room at z 0. A desk on legs fills the alcove against its back wall.

    private static let deskCenter = SIMD3<Float>(1.25, 0.38, -0.75)
    private static let deskSize = SIMD3<Float>(1.88, 0.76, 0.88)
    private static var deskFront: Float { deskCenter.z + deskSize.z / 2 }

    private func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>, height: Float = height) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        let yaw = atan2(along.x, along.y) + .pi / 2
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, height / 2, middle.y), width: simd_length(along), height: height, yaw: yaw)
    }

    private func floor(minimum: SIMD2<Float>, maximum: SIMD2<Float>) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        let center = (minimum + maximum) / 2
        matrix.columns.3 = SIMD4(center.x, 0, center.y, 1)
        let size = maximum - minimum
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: size.x, y: size.y, z: 0))
    }

    private func alcoveRoom() throws -> RoomGeometry {
        let outline: [SIMD2<Float>] = [SIMD2(-3, 0), SIMD2(0.3, 0), SIMD2(0.3, -1.2), SIMD2(2.2, -1.2), SIMD2(2.2, 3.9), SIMD2(-3, 3.9)]
        var surfaces = try zip(outline, outline.dropFirst() + [outline[0]]).map { try wall($0, $1) }
        surfaces.append(try floor(minimum: SIMD2(-3, -1.2), maximum: SIMD2(2.2, 3.9)))
        let desk = try AirflowTestRooms.object("table", center: Self.deskCenter, size: Self.deskSize)
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(1.6, 0.45, 0.35), size: SIMD3(0.6, 0.9, 0.6))
        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: [desk, chair], capturedAt: AirflowTestRooms.date)
    }

    private func register(at position: SIMD3<Float> = SIMD3(1.9, 0.013, -0.9)) throws -> HVACAnnotation {
        var vent = try AirflowTestRooms.vent(.supply, at: position, pattern: .unknown, surfaceNormal: SIMD3(0, 1, 0))
        vent.widthMeters = 0.42
        vent.heightMeters = 0.11
        return vent
    }

    private func alcoveVents() throws -> (supply: HVACAnnotation, returnVent: HVACAnnotation, exhaust: HVACAnnotation) {
        (
            try register(),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(1.2, 2.06, -1.19), surfaceNormal: SIMD3(0, 0, 1)),
            try AirflowTestRooms.vent(.exhaust, at: SIMD3(-1.6, 1.92, 3.89), surfaceNormal: SIMD3(0, 0, -1))
        )
    }

    private func estimate(_ geometry: RoomGeometry, _ hvac: [HVACAnnotation], detail: AirflowDetail) throws -> AirflowEstimate {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true))
    }

    /// The outlet a pathway ends at, when it reached one.
    private func outlet(of line: AirflowStreamline, among outlets: [HVACAnnotation]) -> UUID? {
        guard line.termination == .reachedSink, let last = line.points.last?.simd else { return nil }
        return outlets.min { simd_distance($0.transform.position, last) < simd_distance($1.transform.position, last) }?.id
    }

    /// Where each pathway first leaves the space under a desk, seen from above: the side it crosses.
    private enum Side { case front, back, left, right }

    private func exits(of lines: [AirflowStreamline], deskCenter: SIMD3<Float>, deskSize: SIMD3<Float>) -> [Side] {
        let half = deskSize / 2
        let top = deskCenter.y + half.y
        func under(_ point: CodableVector3) -> Bool {
            abs(point.x - deskCenter.x) <= half.x && abs(point.z - deskCenter.z) <= half.z && point.y < top
        }
        return lines.compactMap { line in
            guard let index = line.points.indices.dropLast().first(where: { under(line.points[$0]) && !under(line.points[$0 + 1]) }) else { return nil }
            let point = line.points[index + 1]
            let dx = (point.x - deskCenter.x) / half.x
            let dz = (point.z - deskCenter.z) / half.z
            if abs(dz) >= abs(dx) { return dz > 0 ? .front : .back }
            return dx > 0 ? .right : .left
        }
    }

    func testAirUnderTheDeskLeavesOnlyThroughItsOpenFront() throws {
        let vents = try alcoveVents()
        for detail in AirflowDetail.allCases {
            let lines = try estimate(try alcoveRoom(), [vents.supply, vents.returnVent, vents.exhaust], detail: detail).streamlines
            let sides = exits(of: lines, deskCenter: Self.deskCenter, deskSize: Self.deskSize)
            XCTAssertFalse(sides.isEmpty, "\(detail): air leaves the space under the desk")
            XCTAssertTrue(sides.allSatisfy { $0 == .front }, "\(detail): \(sides)")
        }
    }

    func testEveryOutletGetsItsShareAndLessReachesOne() throws {
        let vents = try alcoveVents()
        let outlets = [vents.returnVent, vents.exhaust]
        for detail in [AirflowDetail.normal, .more] {
            let lines = try estimate(try alcoveRoom(), [vents.supply] + outlets, detail: detail).streamlines
            let ends = lines.compactMap { outlet(of: $0, among: outlets) }
            XCTAssertTrue(ends.contains(vents.returnVent.id), "\(detail): no pathway ends at the return")
            XCTAssertTrue(ends.contains(vents.exhaust.id), "\(detail): no pathway ends at the exhaust")
        }
        let less = try estimate(try alcoveRoom(), [vents.supply] + outlets, detail: .less).streamlines
        XCTAssertEqual(less.count, 1)
        XCTAssertNotNil(less.first.flatMap { outlet(of: $0, among: outlets) })
    }

    func testAirReachesWellIntoTheMainRoom() throws {
        let vents = try alcoveVents()
        let lines = try estimate(try alcoveRoom(), [vents.supply, vents.returnVent, vents.exhaust], detail: .normal).streamlines
        XCTAssertTrue(lines.contains { $0.points.contains { $0.z > Self.deskFront + 1.0 } })
    }

    func testCloseOutletIsNamedAndTheVentIsNotCalledCovered() throws {
        let vents = try alcoveVents()
        let notes = try estimate(try alcoveRoom(), [vents.supply, vents.returnVent, vents.exhaust], detail: .normal).ventNotes ?? []
        let kinds = notes.filter { $0.hvacID == vents.supply.id }.map(\.kind)
        XCTAssertTrue(kinds.contains(.shortWayToOutlet), "\(kinds)")
        XCTAssertFalse(kinds.contains(.coveredByFurniture), "\(kinds)")
    }

    func testFarOutletsGiveNoShortWayNote() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        let notes = try estimate(try AirflowTestRooms.standardRoom(), vents, detail: .normal).ventNotes ?? []
        XCTAssertFalse(notes.contains { $0.kind == .shortWayToOutlet })
    }

    /// As in the owner's room, the exhaust hangs on the main room's wall beside the alcove, around the corner of
    /// the alcove's side wall: the straight line to it runs through that wall. Drift goes around the corner.
    func testDriftGoesAroundTheAlcoveCornerToAnExhaustBesideIt() throws {
        let vents = try alcoveVents()
        let exhaust = try AirflowTestRooms.vent(.exhaust, at: SIMD3(-1.6, 1.92, 0.01), surfaceNormal: SIMD3(0, 0, 1))
        let space = try XCTUnwrap(AirflowSpace(geometry: try alcoveRoom()))
        let route = try XCTUnwrap(AirflowDriftRoute(to: exhaust.transform.position, in: space))
        let inAlcove = SIMD3<Float>(1.0, 0.7, -0.2)
        XCTAssertNotEqual(space.withoutObstacles.trace(from: inAlcove, to: exhaust.transform.position), .clear, "the straight way runs through a wall")
        XCTAssertGreaterThan(try XCTUnwrap(route.direction(from: inAlcove)).z, 0, "drift first moves out of the alcove")
        for detail in [AirflowDetail.normal, .more] {
            let lines = try estimate(try alcoveRoom(), [vents.supply, vents.returnVent, exhaust], detail: detail).streamlines
            XCTAssertTrue(lines.contains { $0.termination == .reachedSink && simd_distance($0.points.last?.simd ?? .zero, exhaust.transform.position) <= AirflowConstants.sinkClampDistanceMeters + 1e-4 }, "\(detail)")
        }
    }

    // MARK: Other desks

    func testFreeStandingDeskLetsAirOutOnMoreThanOneSide() throws {
        let center = SIMD3<Float>(0, 0.38, 0)
        let size = SIMD3<Float>(1.88, 0.76, 0.88)
        let desk = try AirflowTestRooms.object("table", center: center, size: size)
        let supply = try register(at: SIMD3(0, 0.013, 0))
        let vents = [
            supply,
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 2, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        let lines = try estimate(try AirflowTestRooms.standardRoom(objects: [desk]), vents, detail: .normal).streamlines
        let sides = Set(exits(of: lines, deskCenter: center, deskSize: size).map { "\($0)" })
        XCTAssertGreaterThan(sides.count, 1, "\(sides)")
    }

    func testDeskClosedOnAllFourSidesKeepsItsAirAndSaysSo() throws {
        let center = SIMD3<Float>(0, 0.38, 0)
        let size = SIMD3<Float>(1.88, 0.76, 0.88)
        let desk = try AirflowTestRooms.object("table", center: center, size: size)
        // A box of walls 5 cm outside each side of the desk, as high as the room.
        let x: Float = size.x / 2 + 0.05
        let z: Float = size.z / 2 + 0.05
        let box = try [
            wall(SIMD2(-x, -z), SIMD2(x, -z), height: 3), wall(SIMD2(x, -z), SIMD2(x, z), height: 3),
            wall(SIMD2(x, z), SIMD2(-x, z), height: 3), wall(SIMD2(-x, z), SIMD2(-x, -z), height: 3),
        ]
        let supply = try register(at: SIMD3(0, 0.013, 0))
        let vents = [supply, try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 2, 0), surfaceNormal: SIMD3(-1, 0, 0))]
        let result = try estimate(try AirflowTestRooms.standardRoom(extraSurfaces: box, objects: [desk]), vents, detail: .normal)
        let fromSupply = result.streamlines.filter { $0.sourceHVACID == supply.id }
        XCTAssertFalse(fromSupply.isEmpty)
        XCTAssertTrue(exits(of: fromSupply, deskCenter: center, deskSize: size).isEmpty, "no pathway leaves the boxed desk")
        XCTAssertTrue(result.ventNotes?.contains { $0.hvacID == supply.id && $0.kind == .coveredByFurniture } ?? false)
    }

    // MARK: Words

    func testNewNoteAndLegendRead() {
        XCTAssertEqual(ReviewAirflowText.noteText(.shortWayToOutlet), "A return or exhaust is close to this supply. Part of its air may go there without passing through the room.")
        XCTAssertEqual(ReviewAirflowText.temperatureLegend, "Warm air rises, cool air stays low. The app does not know which it is.")
    }
}
