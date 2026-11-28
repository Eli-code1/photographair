import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 142 (audit VENT-4, VENT-5, VENT-6): the room rules judge a candidate by the floor under it and the ceiling over
/// it, as RoomPlan's room model shows them, not by one floor and one ceiling height per room. Made-up rooms only (the
/// owner's rooms are a test set and never enter the repository).
final class HVACUnevenRoomRulesTests: XCTestCase {
    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.6, height: Float = 0.6) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.7, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    private func floor(x: ClosedRange<Float>, z: ClosedRange<Float>, y: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>((x.lowerBound + x.upperBound) / 2, y, (z.lowerBound + z.upperBound) / 2, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix),
                           dimensions: CodableVector3(x: x.upperBound - x.lowerBound, y: z.upperBound - z.lowerBound, z: 0))
    }

    /// A wall from `a` to `b` on the floor plan (x, z), standing on y 0, `height` tall.
    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>, height: Float) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        // Its width runs along local X, which +X turned by yaw about +Y makes (cos yaw, 0, -sin yaw).
        let yaw = atan2(-along.y, along.x)
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, height / 2, middle.y), width: simd_length(along), height: height, yaw: yaw)
    }

    // MARK: A lowered part of the ceiling

    /// 6 by 4 m (x -3...3, z -2...2), a 2.7 m ceiling, lowered 30 cm to 2.4 m over the east third (x 1...3). RoomPlan's
    /// walls show it: the east wall and the east parts of the long walls are 2.4 m tall.
    private func roomWithALoweredThird() throws -> RoomGeometry {
        let surfaces = [
            try wall(from: SIMD2(-3, -2), to: SIMD2(1, -2), height: 2.7),
            try wall(from: SIMD2(1, -2), to: SIMD2(3, -2), height: 2.4),
            try wall(from: SIMD2(3, -2), to: SIMD2(3, 2), height: 2.4),
            try wall(from: SIMD2(3, 2), to: SIMD2(1, 2), height: 2.4),
            try wall(from: SIMD2(1, 2), to: SIMD2(-3, 2), height: 2.7),
            try wall(from: SIMD2(-3, 2), to: SIMD2(-3, -2), height: 2.7),
            try floor(x: -3...3, z: -2...2, y: 0),
        ]
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)
    }

    /// Fix round 1: without the mesh, the walls show a lowered part only next to the wall it meets (the diffuser is 0.4 m
    /// from the east wall); farther in, the mesh must show it (`HVACUnevenRoomReviewTests`).
    func testADiffuserInTheLoweredPartOfTheCeilingIsKeptOnTheCeiling() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try roomWithALoweredThird()))
        guard case .kept(let place) = rules.verdict(for: candidate(at: SIMD3(2.6, 2.39, 0.3), normal: SIMD3(0, -1, 0))) else {
            return XCTFail("a diffuser in the lowered part is kept")
        }
        XCTAssertEqual(place.surface, .ceiling)
        // Under the high part, as before.
        guard case .kept(let high) = rules.verdict(for: candidate(at: SIMD3(-1.5, 2.69, 0), normal: SIMD3(0, -1, 0))) else {
            return XCTFail("a diffuser in the high part is kept")
        }
        XCTAssertEqual(high.surface, .ceiling)
    }

    func testSomethingFacingDown30CentimetersUnderTheHighPartIsStillOut() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try roomWithALoweredThird()))
        // The underside of a hanging light in the middle of the high part: no ceiling of the scan is there.
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(-1.5, 2.4, 0), normal: SIMD3(0, -1, 0))), .setAside(.notOnARoomSurface))
    }

    func testTheTopOfAHalfWallIsNoCeiling() throws {
        var geometry = try AirflowTestRooms.standardRoom()
        // A 1.1 m half wall across the room at x 2: the underside of a counter overhang beside it faces down at 1.1 m.
        geometry.surfaces.append(try wall(from: SIMD2(2, -3), to: SIMD2(2, 0), height: 1.1))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
        XCTAssertNotEqual(rules.verdict(for: candidate(at: SIMD3(1.7, 1.08, -1.5), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.2)).isKept, true)
    }

    func testTheListScoresTheLoweredDiffuserOnTheCeiling() throws {
        let geometry = try roomWithALoweredThird()
        let diffuser = candidate(at: SIMD3(2.6, 2.39, 0.3), normal: SIMD3(0, -1, 0))
        let list = HVACCandidateListBuilder.build(
            candidates: [diffuser], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry,
            locale: Locale(identifier: "en_US")
        )
        let row = try XCTUnwrap((list.likely + list.lessLikely).first, "listed")
        XCTAssertEqual(row.score.surfaceContext, .ceiling)
        XCTAssertEqual(row.score.components["ceilingLocation"], 25)
    }

    // MARK: A raised part of the floor

    /// The standard room (8 by 6 by 3 m) with a platform 0.3 m high along its east wall (x 3...4), which RoomPlan reports
    /// as a floor of its own.
    private func roomWithAPlatform() throws -> RoomGeometry {
        try AirflowTestRooms.standardRoom(extraSurfaces: [try floor(x: 3...4, z: -3...3, y: 0.3)])
    }

    private func register(at center: SIMD3<Float>) -> HVACCandidate {
        candidate(at: center, normal: SIMD3(0, 0.6, 0.3), width: 0.3, height: 0.12)
    }

    func testARegisterOnARaisedPartOfTheFloorIsKeptOnTheFloor() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try roomWithAPlatform()))
        guard case .kept(let middle) = rules.verdict(for: register(at: SIMD3(3.5, 0.31, 1))) else { return XCTFail("on the platform") }
        XCTAssertEqual(middle.surface, .floor)
        guard case .kept(let foot) = rules.verdict(for: register(at: SIMD3(3.88, 0.32, -1))) else { return XCTFail("at the wall's foot on the platform") }
        XCTAssertEqual(foot.surface, .floor)
        // On the main floor, as before.
        guard case .kept(let low) = rules.verdict(for: register(at: SIMD3(0, 0.01, 1))) else { return XCTFail("on the main floor") }
        XCTAssertEqual(low.surface, .floor)
    }

    func testSomethingFacingUp30CentimetersOverTheMainFloorIsStillOut() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try roomWithAPlatform()))
        XCTAssertEqual(rules.verdict(for: register(at: SIMD3(0, 0.31, 1))), .setAside(.notOnARoomSurface))
    }

    func testTheListScoresTheRegisterOnThePlatformOnTheFloor() throws {
        let geometry = try roomWithAPlatform()
        let list = HVACCandidateListBuilder.build(
            candidates: [register(at: SIMD3(3.5, 0.31, 1))], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()),
            geometry: geometry, locale: Locale(identifier: "en_US")
        )
        let row = try XCTUnwrap((list.likely + list.lessLikely).first, "listed")
        XCTAssertEqual(row.score.surfaceContext, .floor)
        XCTAssertNil(row.score.components["furnitureHeightSurface"])
    }

    // MARK: Seen through an open door

    /// A 4 by 3 by 2.5 m room (x -2...2, z -1.5...1.5) with an open door in its east wall, and the north wall missing
    /// from the scan, so its walls don't close into one outline.
    private func openRoomWithADoor() throws -> RoomGeometry {
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5)
        surfaces.removeAll { $0.kind == .wall && abs($0.transform.position.z + 1.5) < 0.01 }
        surfaces.append(try AirflowTestRooms.verticalSurface(.door, center: SIMD3(2, 1.0, 0), width: 0.9, height: 2.0, yaw: -.pi / 2, doorIsOpen: true))
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)
    }

    func testWithAnOpenOutlineAVentBeyondTheDoorIsNotThisRooms() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try openRoomWithADoor()))
        // In the hall, seen through the door: a ceiling diffuser and a floor register.
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(2.8, 2.49, 0.1), normal: SIMD3(0, -1, 0))), .setAside(.notOnARoomSurface))
        XCTAssertEqual(rules.verdict(for: register(at: SIMD3(2.6, 0.01, -0.2))), .setAside(.notOnARoomSurface))
        // In this room in front of the door, kept.
        guard case .kept(let inside) = rules.verdict(for: candidate(at: SIMD3(1.5, 2.49, 0), normal: SIMD3(0, -1, 0))) else { return XCTFail("inside") }
        XCTAssertEqual(inside.surface, .ceiling)
    }

    func testWithAnOpenOutlineAVentOutsideNotBeyondADoorIsKeptAsBefore() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try openRoomWithADoor()))
        // Past the missing north wall: inside and outside can't be told there.
        guard case .kept(let place) = rules.verdict(for: candidate(at: SIMD3(0, 2.49, -2.2), normal: SIMD3(0, -1, 0))) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .ceiling)
    }

    func testWithAClosedOutlineAVentAFewCentimetersBehindAWallStays() throws {
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date)
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
        // A ceiling diffuser at the east wall measured 5 cm behind it is this room's; 80 cm behind it is the hall's.
        guard case .kept(let place) = rules.verdict(for: candidate(at: SIMD3(2.05, 2.49, 1), normal: SIMD3(0, -1, 0))) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .ceiling)
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(2.8, 2.49, 1), normal: SIMD3(0, -1, 0))), .setAside(.notOnARoomSurface))
    }
}

private extension HVACCandidateRoomVerdict {
    var isKept: Bool {
        if case .kept = self { return true }
        return false
    }
}
