import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 142, fix round 1 (review 1's probes, as tests): a lower wall top is no ceiling by itself, a furniture top is no
/// floor, and a narrow bulkhead the mesh measured keeps its diffusers. Made-up rooms only.
final class HVACUnevenRoomReviewTests: XCTestCase {
    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.6, height: Float = 0.6, detector: Int = 0) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.7, firstSeen: 0, lastSeen: 5, status: .stable
        )
        made.seenByDetector = detector
        return made
    }

    /// Points every 0.2 m over the rectangle at height `y`.
    private func grid(x: ClosedRange<Float>, z: ClosedRange<Float>, y: Float) -> [SIMD3<Float>] {
        var points: [SIMD3<Float>] = []
        var px = x.lowerBound + 0.1
        while px < x.upperBound {
            var pz = z.lowerBound + 0.1
            while pz < z.upperBound {
                points.append(SIMD3(px, y, pz))
                pz += 0.2
            }
            px += 0.2
        }
        return points
    }

    private func wall(from a: SIMD2<Float>, to b: SIMD2<Float>, height: Float) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, height / 2, middle.y), width: simd_length(along), height: height,
                                                    yaw: atan2(-along.y, along.x))
    }

    private func floor(x: ClosedRange<Float>, z: ClosedRange<Float>, y: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>((x.lowerBound + x.upperBound) / 2, y, (z.lowerBound + z.upperBound) / 2, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix),
                           dimensions: CodableVector3(x: x.upperBound - x.lowerBound, y: z.upperBound - z.lowerBound, z: 0))
    }

    // MARK: A furniture top is no floor

    /// The standard room's floor (8 by 6 m) as the mesh measured it, around a 1.5 by 0.9 m table top at 0.75 m in the middle.
    private func tableLevels() -> RoomLevelParts {
        let floorPoints = grid(x: -4...4, z: -3...3, y: 0).filter { abs($0.x) > 0.75 || abs($0.z) > 0.45 }
        return RoomLevelParts(floorPoints: floorPoints + grid(x: -0.75...0.75, z: -0.45...0.45, y: 0.75), ceilingPoints: [])
    }

    private func thingOnTheTable() -> HVACCandidate {
        candidate(at: SIMD3(0.1, 0.76, 0.05), normal: SIMD3(0, 1, 0), width: 0.3, height: 0.2, detector: 2)
    }

    func testAGrilleOnATableRoomPlanSawStaysOnTheFurnitureWithTheMesh() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.5, 0.75, 0.9))
        let geometry = try AirflowTestRooms.standardRoom(objects: [table])
        XCTAssertEqual(try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry)).verdict(for: thingOnTheTable()), .setAside(.onFurniture))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry, levels: tableLevels()))
        XCTAssertEqual(rules.verdict(for: thingOnTheTable()), .setAside(.onFurniture), "furniture first, with the mesh too")
        let list = HVACCandidateListBuilder.build(
            candidates: [thingOnTheTable()], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry,
            levels: tableLevels(), locale: Locale(identifier: "en_US")
        )
        XCTAssertTrue((list.likely + list.lessLikely).isEmpty, "not listed")
    }

    func testAGrilleOnATableRoomPlanMissedIsNoFloorRegister() throws {
        // The table top doesn't reach a wall, so it is no platform.
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(), levels: tableLevels()))
        XCTAssertEqual(rules.verdict(for: thingOnTheTable()), .setAside(.notOnARoomSurface))
    }

    func testAGrilleOnABedAgainstAWallStaysOnTheFurnitureWithTheMesh() throws {
        // A 1.6 by 2 m bed, 0.5 m high, its head against the north wall; the mesh measured its top and the floor.
        let bed = try AirflowTestRooms.object("bed", center: SIMD3(0, 0.25, -2), size: SIMD3(1.6, 0.5, 2))
        let geometry = try AirflowTestRooms.standardRoom(objects: [bed])
        let floorPoints = grid(x: -4...4, z: -3...3, y: 0).filter { abs($0.x) > 0.8 || $0.z > -1 }
        let levels = RoomLevelParts(floorPoints: floorPoints + grid(x: -0.8...0.8, z: -3...(-1), y: 0.5), ceilingPoints: [])
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry, levels: levels))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(0.2, 0.51, -1.7), normal: SIMD3(0, 1, 0), width: 0.3, height: 0.2, detector: 2)),
                       .setAside(.onFurniture))
    }

    // MARK: A lower wall top is no ceiling by itself

    /// 6 by 4 m (x -3...3, z -2...2), a 2.7 m ceiling lowered to 2.4 m over the east third (x 1...3); RoomPlan's walls there
    /// are 2.4 m tall.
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

    func testAHangingLightInTheHighPartIsOutWithoutTheMesh() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try roomWithALoweredThird()))
        for x: Float in [0.5, 0, -1.0] {
            XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(x, 2.4, 0), normal: SIMD3(0, -1, 0))), .setAside(.notOnARoomSurface), "x \(x)")
        }
    }

    func testTheLoweredDiffuserAwayFromTheWallsIsKeptWithTheMesh() throws {
        let geometry = try roomWithALoweredThird()
        let diffuser = candidate(at: SIMD3(2, 2.39, 0.3), normal: SIMD3(0, -1, 0))
        XCTAssertEqual(try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry)).verdict(for: diffuser), .setAside(.notOnARoomSurface),
                       "1 m from the nearest wall, the walls alone don't say")
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: 1...3, z: -2...2, y: 2.4) + grid(x: -3...1, z: -2...2, y: 2.7))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry, levels: levels))
        guard case .kept(let place) = rules.verdict(for: diffuser) else { return XCTFail("kept with the mesh") }
        XCTAssertEqual(place.surface, .ceiling)
        XCTAssertEqual(try XCTUnwrap(rules.spatialContext(for: diffuser).ceilingY), 2.4, accuracy: 0.001)
        // The light in the high part stays out with the mesh too.
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(0, 2.4, 0), normal: SIMD3(0, -1, 0))), .setAside(.notOnARoomSurface))
    }

    /// The standard 8 by 6 by 3 m room, its east wall reported 2.5 m tall (RoomPlan cut it short).
    private func roomWithAShortWall() throws -> RoomGeometry {
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3)
        surfaces.removeAll { $0.kind == .wall && abs($0.transform.position.x - 4) < 0.01 }
        surfaces.append(try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(4, 1.25, 0), width: 6, height: 2.5, yaw: -.pi / 2))
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)
    }

    func testOneWallCutShortMakesNoCeilingInTheMiddleOfTheRoom() throws {
        let geometry = try roomWithAShortWall()
        let light = candidate(at: SIMD3(0, 2.48, 0), normal: SIMD3(0, -1, 0), width: 0.4, height: 0.4, detector: 2)
        XCTAssertEqual(try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry)).verdict(for: light), .setAside(.notOnARoomSurface))
        let list = HVACCandidateListBuilder.build(
            candidates: [light], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertNil((list.likely + list.lessLikely).first?.score.components["ceilingLocation"])
        // The mesh measured the real ceiling at 3 m all over: the short wall makes no ceiling, even at its foot.
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: -4...4, z: -3...3, y: 3))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry, levels: levels))
        XCTAssertEqual(rules.verdict(for: light), .setAside(.notOnARoomSurface))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(3.7, 2.48, 0), normal: SIMD3(0, -1, 0), width: 0.4, height: 0.4)), .setAside(.notOnARoomSurface))
    }

    // MARK: A narrow bulkhead the mesh measured

    func testASlotAndASquareDiffuserInANarrowBulkheadAreKept() throws {
        // A 0.4 m bulkhead at 2.6 m along the south wall (z -3...-2.6), the rest of the ceiling at 3 m; the walls are
        // full height, as RoomPlan usually draws them under a bulkhead.
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: -4...4, z: -3...(-2.6), y: 2.6) + grid(x: -4...4, z: -2.6...3, y: 3))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(), levels: levels))
        for (width, height) in [(Float(0.6), Float(0.1)), (0.25, 0.25)] {
            guard case .kept(let place) = rules.verdict(for: candidate(at: SIMD3(0, 2.59, -2.8), normal: SIMD3(0, -1, 0), width: width, height: height))
            else { return XCTFail("\(width) by \(height) kept") }
            XCTAssertEqual(place.surface, .ceiling)
        }
    }

    func testTheUndersideOfAWideHoodTwoMetersUpIsNoCeiling() throws {
        // A 1.2 by 0.6 m hood whose underside is 2 m up, over the hob along the south wall; the rest of the ceiling at 3 m.
        let hood = grid(x: -0.6...0.6, z: -3...(-2.4), y: 2.0)
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: hood + grid(x: -4...4, z: -3...3, y: 3))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(), levels: levels))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(0, 1.99, -2.7), normal: SIMD3(0, -1, 0), width: 0.25, height: 0.25)), .setAside(.notOnARoomSurface))
    }

    // MARK: Answers to a vent added by hand

    func testAVentAddedByHandInTheLoweredPartIsRecordedOnTheCeiling() throws {
        let geometry = try roomWithALoweredThird()
        // A diffuser 0.4 m from the east wall, under the lowered part; the app saw it and set it aside.
        var seen = candidate(at: SIMD3(2.6, 2.39, 0.3), normal: SIMD3(0, -1, 0))
        seen.status = .seenNotShown
        let vent = HVACAnnotation(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(2.6, 2.39, 0.3), normal: SIMD3(0, -1, 0)),
            widthMeters: 0.6, heightMeters: 0.6, surfaceNormal: CodableVector3(x: 0, y: -1, z: 0), detectionMethod: .manual,
            userConfirmed: true, createdAt: AnnotationEditorTestSupport.date, updatedAt: AnnotationEditorTestSupport.date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userConfirmed, detectionMethod: .manual, estimated: true)
        )
        func entry(_ rules: HVACCandidateRoomRules?) -> HVACAnswerEntry {
            HVACAnswerEntryBuilder.addedByHand(vent, candidates: [seen], annotations: RoomAnnotations(roomID: UUID()), context: geometry.spatialContext,
                                               rules: rules, projectID: UUID(), roomID: UUID(), date: AnnotationEditorTestSupport.date)
        }
        XCTAssertNotEqual(entry(nil).facts.surfaceContext, .ceiling, "at the room's one ceiling, 31 cm off")
        XCTAssertEqual(entry(HVACCandidateRoomRules(geometry: geometry)).facts.surfaceContext, .ceiling)
    }


    // MARK: Fix round 2 (review 2's probes)

    /// The standard room's south wall replaced by one `height` tall.
    private func standardRoom(southWallHeight height: Float) throws -> RoomGeometry {
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3)
        surfaces.removeAll { $0.kind == .wall && abs($0.transform.position.z + 3) < 0.01 }
        surfaces.append(try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, height / 2, -3), width: 8, height: height, yaw: 0))
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)
    }

    private func isKept(_ verdict: HVACCandidateRoomVerdict) -> Bool {
        if case .kept = verdict { return true }
        return false
    }

    func testTheUndersideOfALongHighShelfIsNoCeiling() throws {
        // A 0.4 m deep wire shelf 2.0 m up along the south wall, 3 m long (1.2 square meters); the real ceiling at 3 m.
        let shelf = grid(x: -1.5...1.5, z: -3...(-2.6), y: 2.0)
        let ceiling = grid(x: -4...4, z: -3...3, y: 3).filter { !($0.z < -2.6 && abs($0.x) < 1.5) }
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(),
                                                         levels: RoomLevelParts(floorPoints: [], ceilingPoints: shelf + ceiling)))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(0.2, 1.99, -2.8), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.3, detector: 2)),
                       .setAside(.notOnARoomSurface))
    }

    func testAGrilleOnABedRoomPlanMissedAgainstOneWallIsNoFloorRegister() throws {
        // A 2 by 1.6 m bed top 0.55 m up against the west wall only, no RoomPlan box.
        let bed = grid(x: -4...(-2), z: -0.8...0.8, y: 0.55)
        let floorPoints = grid(x: -4...4, z: -3...3, y: 0).filter { !($0.x < -2 && abs($0.z) < 0.8) }
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(),
                                                         levels: RoomLevelParts(floorPoints: floorPoints + bed, ceilingPoints: [])))
        XCTAssertEqual(rules.verdict(for: candidate(at: SIMD3(-3, 0.56, 0.1), normal: SIMD3(0, 1, 0), width: 0.3, height: 0.2, detector: 2)),
                       .setAside(.notOnARoomSurface))
    }

    func testASoffitTheMeshMissedOrSawInPartKeepsItsDiffuser() throws {
        // A 0.5 m soffit at 2.4 m along the south wall, which RoomPlan drew 2.4 m tall; the diffuser 0.25 m from the wall.
        let geometry = try standardRoom(southWallHeight: 2.4)
        let diffuser = candidate(at: SIMD3(0, 2.39, -2.75), normal: SIMD3(0, -1, 0), width: 0.3, height: 0.3, detector: 2)
        let mainOnly = grid(x: -4...4, z: -2.5...3, y: 3)
        for (label, points) in [("the main ceiling only", mainOnly), ("and 0.8 square meters of the soffit", mainOnly + grid(x: -0.8...0.8, z: -3...(-2.5), y: 2.4)),
                                ("no ceiling at all", [])] {
            let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry, levels: RoomLevelParts(floorPoints: grid(x: -4...4, z: -3...3, y: 0), ceilingPoints: points)))
            XCTAssertTrue(isKept(rules.verdict(for: diffuser)), label)
        }
    }

    func testAClosetWithASmallCeilingKeepsItsDiffuser() throws {
        // A closet scanned as its own room, 0.9 by 0.9 m, its whole 0.81 square meter ceiling measured; walls at the
        // ceiling, and drawn 10 cm short.
        let levels = RoomLevelParts(floorPoints: [], ceilingPoints: grid(x: -0.45...0.45, z: -0.45...0.45, y: 2.4))
        let diffuser = candidate(at: SIMD3(0, 2.39, 0), normal: SIMD3(0, -1, 0), width: 0.25, height: 0.25, detector: 2)
        for height: Float in [2.4, 2.3] {
            let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 0.9, length: 0.9, height: height), capturedAt: AirflowTestRooms.date)
            XCTAssertTrue(isKept(try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry, levels: levels)).verdict(for: diffuser)), "walls \(height) m")
        }
    }

}
