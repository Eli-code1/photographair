import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b85, fix round 1 (the controller: a vent that's really inside the room must never be moved). Rooms that
/// aren't a closed box: an L, a partition across the room, a gap in a wall, three walls, a doorway, furniture, and
/// two ceiling heights. Floors at 0.
final class VentsMovedInRoomShapesTests: XCTestCase {
    private let standoff = VentIntoRoomConstants.standoffMeters

    /// A wall standing on the floor along a->b (x, z), `height` tall.
    private func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>, height: Float = 3) throws -> RoomSurface {
        let along = b - a
        let yaw = atan2(-along.y, along.x)
        let middle = (a + b) / 2
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, height / 2, middle.y), width: simd_length(along), height: height, yaw: yaw)
    }

    private func floor(minX: Float, maxX: Float, minZ: Float, maxZ: Float) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>((minX + maxX) / 2, 0, (minZ + maxZ) / 2, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: maxX - minX, y: maxZ - minZ, z: 0))
    }

    private func room(_ surfaces: [RoomSurface], objects: [RoomObject] = []) -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: AirflowTestRooms.date)
    }

    /// The 8 x 6 box's walls, x from -4 to 4, z from -3 to 3.
    private func boxWalls(height: Float = 3) throws -> [RoomSurface] {
        [
            try wall(SIMD2(-4, -3), SIMD2(4, -3), height: height), try wall(SIMD2(4, -3), SIMD2(4, 3), height: height),
            try wall(SIMD2(4, 3), SIMD2(-4, 3), height: height), try wall(SIMD2(-4, 3), SIMD2(-4, -3), height: height),
        ]
    }

    private func vent(_ type: HVACType, _ x: Float, _ y: Float, _ z: Float, normal: SIMD3<Float>?) throws -> HVACAnnotation {
        try AirflowTestRooms.vent(type, at: SIMD3(x, y, z), surfaceNormal: normal)
    }

    private let down = SIMD3<Float>(0, -1, 0)
    private let up = SIMD3<Float>(0, 1, 0)

    private func assertStays(_ vents: [HVACAnnotation], in geometry: RoomGeometry, file: StaticString = #filePath, line: UInt = #line) {
        for vent in vents {
            let saved = VentIntoRoom.move(vent, geometry: geometry)?.vent ?? vent
            XCTAssertEqual(saved.transform, vent.transform, "moved from \(vent.transform.position)", file: file, line: line)
        }
    }

    // MARK: Odd shapes: inside vents stay

    /// An L: the west arm x -4...0, z -3...3; the east arm x 0...4, z -3...0. The cut-out corner (x 0...4,
    /// z 0...3) is outside.
    private func lRoom() throws -> RoomGeometry {
        let corners: [SIMD2<Float>] = [SIMD2(-4, -3), SIMD2(4, -3), SIMD2(4, 0), SIMD2(0, 0), SIMD2(0, 3), SIMD2(-4, 3)]
        let walls = try corners.indices.map { try wall(corners[$0], corners[($0 + 1) % corners.count]) }
        return room(walls + [try floor(minX: -4, maxX: 0, minZ: -3, maxZ: 3), try floor(minX: 0, maxX: 4, minZ: -3, maxZ: 0)])
    }

    func testInAnLShapedRoomVentsInEachArmAndByTheInnerCornerStay() throws {
        assertStays([
            try vent(.supply, 2, 3, -1.5, normal: down),
            try vent(.returnAir, -2, 2.9, 2, normal: down),
            try vent(.supply, -0.1, 2.9, 0.1, normal: down),
            try vent(.returnAir, 0, 1.5, 1.5, normal: SIMD3(-1, 0, 0)),
            try vent(.exhaust, 2, 1.5, 0, normal: SIMD3(0, 0, -1)),
            try vent(.supply, 3, 0, -2, normal: up),
        ], in: try lRoom())
    }

    /// A closet scanned as its own four walls inside the box (x 1...3, z -2...0): two closed loops are not one
    /// outline to trust, so a vent in the closet stays, and so does one outside the box.
    func testAClosetScannedAsItsOwnWallsInsideTheRoomMovesNothing() throws {
        let closet: [SIMD2<Float>] = [SIMD2(1, -2), SIMD2(3, -2), SIMD2(3, 0), SIMD2(1, 0)]
        let closetWalls = try closet.indices.map { try wall(closet[$0], closet[($0 + 1) % closet.count]) }
        let geometry = room(try boxWalls() + closetWalls + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        assertStays([
            try vent(.supply, 2, 2.9, -1, normal: down),
            try vent(.returnAir, 2, 1.5, -1.9, normal: SIMD3(0, 0, 1)),
            try vent(.supply, 5, 2.9, 0, normal: down),
        ], in: geometry)
    }

    func testInAnLShapedRoomAVentInTheCutOutCornerIsMovedIntoTheRoom() throws {
        let geometry = try lRoom()
        let cutOut = try vent(.supply, 2, 2.95, 1.5, normal: down)
        let move = try XCTUnwrap(VentIntoRoom.move(cutOut, geometry: geometry))
        XCTAssertLessThan(move.vent.transform.position.z, 0)
        XCTAssertEqual(move.vent.transform.position.y, 3 - standoff, accuracy: 1e-3)
        assertStays([move.vent], in: geometry)
    }

    func testAPartitionAcrossTheRoomMovesNothing() throws {
        let geometry = room(try boxWalls() + [try wall(SIMD2(0, -3), SIMD2(0, 3)), try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        assertStays([
            try vent(.supply, -2, 2.9, 0, normal: down),
            try vent(.supply, 2, 2.9, 0, normal: down),
            try vent(.returnAir, 0, 1.5, 1, normal: SIMD3(1, 0, 0)),
            try vent(.returnAir, 0.3, 1.5, 1, normal: SIMD3(-1, 0, 0)),
            try vent(.exhaust, 3, 1.2, 0.5, normal: SIMD3(-1, 0, 0)),
        ], in: geometry)
    }

    func testARoomWithAGapInOneWallMovesNothingOutsideThatGapsLine() throws {
        // The east wall reaches only from z -3 to 0: the scan missed the rest.
        let walls = [try wall(SIMD2(-4, -3), SIMD2(4, -3)), try wall(SIMD2(4, -3), SIMD2(4, 0)), try wall(SIMD2(4, 3), SIMD2(-4, 3)), try wall(SIMD2(-4, 3), SIMD2(-4, -3))]
        let geometry = room(walls + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        assertStays([
            try vent(.supply, 0, 2.9, 0, normal: down),
            try vent(.supply, 3.5, 2.9, 1.5, normal: down),
            try vent(.returnAir, 3.95, 1.2, -1.5, normal: SIMD3(-1, 0, 0)),
            try vent(.returnAir, 6, 1.5, -1.5, normal: SIMD3(-1, 0, 0)),
        ], in: geometry)
    }

    func testARoomWithThreeWallsMovesNoVentSideways() throws {
        let walls = [try wall(SIMD2(-4, -3), SIMD2(4, -3)), try wall(SIMD2(4, 3), SIMD2(-4, 3)), try wall(SIMD2(-4, 3), SIMD2(-4, -3))]
        let geometry = room(walls + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        assertStays([
            try vent(.supply, 0, 2.9, 0, normal: down),
            try vent(.supply, 3.5, 2.9, 0, normal: down),
            try vent(.returnAir, 2, 1.5, 2.99, normal: SIMD3(0, 0, -1)),
            try vent(.supply, 4.5, 2.5, 0, normal: down),
        ], in: geometry)
    }

    func testAVentInADoorwayStays() throws {
        // A door in the west wall, and a west wall split around an opening with nothing in it.
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-4, 1, 0), width: 0.9, height: 2, yaw: .pi / 2)
        let withDoor = room(try boxWalls() + [door, try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        assertStays([try vent(.returnAir, -4.005, 1, 0, normal: SIMD3(1, 0, 0)), try vent(.returnAir, -3.99, 1.95, 0, normal: SIMD3(1, 0, 0))], in: withDoor)

        let opening = try AirflowTestRooms.verticalSurface(.opening, center: SIMD3(-4, 1, 0), width: 0.9, height: 2, yaw: .pi / 2)
        let split = [try wall(SIMD2(-4, -3), SIMD2(4, -3)), try wall(SIMD2(4, -3), SIMD2(4, 3)), try wall(SIMD2(4, 3), SIMD2(-4, 3)),
                     try wall(SIMD2(-4, 3), SIMD2(-4, 0.45)), try wall(SIMD2(-4, -0.45), SIMD2(-4, -3))]
        let withOpening = room(split + [opening, try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        assertStays([try vent(.returnAir, -4.02, 1, 0, normal: SIMD3(1, 0, 0)), try vent(.supply, -3.5, 2.9, 0, normal: down)], in: withOpening)
    }

    func testAVentOnATableTopStays() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))
        let geometry = room(try boxWalls() + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)], objects: [table])
        assertStays([try vent(.supply, 1, 0.75, 1, normal: up), try vent(.unknown, 1.2, 0.76, 1.1, normal: nil)], in: geometry)
    }

    // MARK: The surface by where the vent is

    func testACeilingVentWithANoisyFacingGoesToTheCeilingNeverTheFloor() throws {
        let geometry = room(try boxWalls(height: 2.5) + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        let noisy = try vent(.returnAir, 1, 2.9, 1, normal: SIMD3(0, 0.8, 0.1))
        let move = try XCTUnwrap(VentIntoRoom.move(noisy, geometry: geometry))
        XCTAssertEqual(move.surface, .ceiling)
        XCTAssertEqual(move.to.y, 2.5 - standoff, accuracy: 1e-3)
        XCTAssertFalse(move.isFar)
        XCTAssertTrue(move.turned, "it now faces into the room")
        XCTAssertLessThan(move.vent.surfaceNormal?.y ?? 0, -0.99)
    }

    func testAFloorRegisterWithAFacingThatReadsAsCeilingGoesToTheFloor() throws {
        let geometry = room(try boxWalls() + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        let move = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, 1, -0.08, 1, normal: SIMD3(0.1, -0.9, 0)), geometry: geometry))
        XCTAssertEqual(move.surface, .floor)
        XCTAssertEqual(move.to.y, standoff, accuracy: 1e-3)
    }

    // MARK: Two ceiling heights

    /// x -10...0 is 2.4 m high, x 0...2 is 3 m high; z -3...3.
    private func twoHeights() throws -> RoomGeometry {
        room([
            try wall(SIMD2(-10, -3), SIMD2(0, -3), height: 2.4), try wall(SIMD2(0, -3), SIMD2(2, -3), height: 3),
            try wall(SIMD2(2, -3), SIMD2(2, 3), height: 3), try wall(SIMD2(2, 3), SIMD2(0, 3), height: 3),
            try wall(SIMD2(0, 3), SIMD2(-10, 3), height: 2.4), try wall(SIMD2(-10, 3), SIMD2(-10, -3), height: 2.4),
            try floor(minX: -10, maxX: 2, minZ: -3, maxZ: 3),
        ])
    }

    func testWithTwoCeilingHeightsAVentUnderTheTallPartStays() throws {
        assertStays([try vent(.supply, 1, 3, 0, normal: down), try vent(.supply, 1, 2.95, 1, normal: down), try vent(.supply, -0.2, 2.9, 0, normal: down)], in: try twoHeights())
    }

    func testWithTwoCeilingHeightsAVentAboveTheLowPartGoesUnderTheLowCeiling() throws {
        let move = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, -9, 2.7, 0, normal: down), geometry: try twoHeights()))
        XCTAssertEqual(move.to.y, 2.4 - standoff, accuracy: 1e-3)
        let tall = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, 1, 3.2, 0, normal: down), geometry: try twoHeights()))
        XCTAssertEqual(tall.to.y, 3 - standoff, accuracy: 1e-3)
    }

    // MARK: Recorded, and once

    private typealias Support = AnnotationEditorTestSupport

    private func gapRoom() throws -> RoomGeometry {
        let walls = [try wall(SIMD2(-4, -3), SIMD2(4, -3)), try wall(SIMD2(4, -3), SIMD2(4, 0)), try wall(SIMD2(4, 3), SIMD2(-4, 3)), try wall(SIMD2(-4, 3), SIMD2(-4, -3))]
        return room(walls + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
    }

    private func store(geometry: RoomGeometry, vents: [HVACAnnotation]) async throws -> (InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
        var annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        annotations.hvac = vents
        try await store.saveAnnotations(annotations, projectID: projectID)
        return (store, projectID, roomID)
    }

    func testAVentOutsideAnOpenOutlineIsLeftAndRecordedAsSuch() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try gapRoom(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let saved = try await editor.addManualHVAC(
            type: .returnAir, transform: try SpatialTransform(translation: SIMD3(6, 1.5, -1.5)), surfaceNormal: SIMD3(-1, 0, 0),
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date
        )
        XCTAssertEqual(saved.transform.position, SIMD3(6, 1.5, -1.5))
        let log = try await store.loadVentMoveLog(projectID: projectID, roomID: roomID).records
        XCTAssertEqual(log.map(\.outcome), [.notMovedOutlineOpen])
        XCTAssertEqual(log.first?.source, .cameraPlacement)
        XCTAssertEqual(log.first?.distanceMeters, 0)
        XCTAssertEqual(log.first?.outside, [])
    }

    func testTheEstimatesOwnSnapStillCoversAVentJustBehindAWallOfAnOpenOutline() async throws {
        let behind = try vent(.returnAir, 4.04, 1.5, -1.5, normal: SIMD3(-1, 0, 0))
        let geometry = try gapRoom()
        XCTAssertEqual(VentIntoRoom.move(behind, geometry: geometry)?.outcome, .notMovedOutlineOpen)
        let (store, projectID, roomID) = try await store(geometry: geometry, vents: [behind])
        await VentMoveRecording.recordEstimateFallback(input: AirflowInput(geometry: geometry, hvac: [behind], includeStreamlines: true), store: store, projectID: projectID, roomID: roomID)
        let log = try await store.loadVentMoveLog(projectID: projectID, roomID: roomID).records
        XCTAssertEqual(log.map(\.source), [.estimateFallback])
    }

    func testASecondOpenMovesNothingAndLogsNothing() async throws {
        let closed = room(try boxWalls() + [try floor(minX: -4, maxX: 4, minZ: -3, maxZ: 3)])
        let (store, projectID, roomID) = try await store(geometry: closed, vents: [try vent(.returnAir, -4.07, 1.2, 0, normal: SIMD3(1, 0, 0))])
        let first = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        let logged = try await store.loadVentMoveLog(projectID: projectID, roomID: roomID).records
        XCTAssertEqual(logged.map(\.outcome), [.moved])
        XCTAssertTrue(VentIntoRoom.moves(first.hvac, geometry: closed).isEmpty, "a moved vent is inside")
        let second = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(second, first)
        let after = try await store.loadVentMoveLog(projectID: projectID, roomID: roomID).records
        XCTAssertEqual(after, logged)
    }

    func testAVentLeftOutsideAnOpenOutlineIsLoggedOnceOverTwoOpensAndNeverSaved() async throws {
        let outside = try vent(.supply, 6, 1.5, -1.5, normal: SIMD3(-1, 0, 0))
        let (store, projectID, roomID) = try await store(geometry: try gapRoom(), vents: [outside])
        let first = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(first.hvac, [outside], "not even its updatedAt changes")
        _ = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        let log = try await store.loadVentMoveLog(projectID: projectID, roomID: roomID).records
        XCTAssertEqual(log.map(\.outcome), [.notMovedOutlineOpen])
        XCTAssertEqual(log.map(\.source), [.roomOpened])
        let counts = await VentMoveRecording.counts(store: store)
        XCTAssertEqual(counts.total, 0)
        XCTAssertEqual(counts.notMoved, 1)
    }
}
