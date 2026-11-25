import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b85: a vent saved outside the room model is moved into the room for real, and every move is
/// recorded. The room is the standard 8 x 6 x 3 m test room: X from -4 to 4, Z from -3 to 3, the
/// floor at 0 and the ceiling at 3.
final class VentsMovedInTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let standoff = VentIntoRoomConstants.standoffMeters

    private func room() throws -> RoomGeometry {
        try AirflowTestRooms.standardRoom()
    }

    private func vent(_ type: HVACType, at position: SIMD3<Float>, normal: SIMD3<Float>?) throws -> HVACAnnotation {
        try AirflowTestRooms.vent(type, at: position, surfaceNormal: normal)
    }

    private func assertPosition(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, accuracy: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(simd_distance(actual, expected), accuracy, "\(actual) is not \(expected)", file: file, line: line)
    }

    // MARK: The rule

    func testASupply2CentimetersBehindAWallIsMovedJustInFrontOfIt() throws {
        let behind = try vent(.supply, at: SIMD3(-4.02, 1.5, 0.4), normal: SIMD3(1, 0, 0))
        let move = try XCTUnwrap(VentIntoRoom.move(behind, geometry: try room()))
        assertPosition(move.to, SIMD3(-4 + standoff, 1.5, 0.4))
        assertPosition(move.vent.transform.position, move.to)
        XCTAssertEqual(move.from, behind.transform.position)
        XCTAssertEqual(move.surface, .wall)
        XCTAssertEqual(move.outside, [.outsideWalls])
        XCTAssertEqual(move.distanceMeters, 0.02 + standoff, accuracy: 1e-3)
        XCTAssertFalse(move.isFar)
        XCTAssertTrue(move.isSurfaceNearby)
        XCTAssertFalse(move.turned)
        XCTAssertEqual(move.vent.surfaceNormal, behind.surfaceNormal, "a vent that already faces the room keeps its own facing")
        XCTAssertEqual(move.vent.widthMeters, behind.widthMeters, "the size stays")
    }

    func testAReturn2MetersOutsideIsMovedOntoTheNearestWallAndIsFar() throws {
        let far = try vent(.returnAir, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0))
        let move = try XCTUnwrap(VentIntoRoom.move(far, geometry: try room()))
        assertPosition(move.to, SIMD3(-4 + standoff, 1.2, 1))
        XCTAssertEqual(move.surface, .wall)
        XCTAssertTrue(move.isFar)
        XCTAssertEqual(move.surfaceDistanceMeters, 2, accuracy: 1e-3)
        XCTAssertFalse(move.isSurfaceNearby, "nothing of the room model was near where it was saved")
        XCTAssertEqual(move.vent.type, .returnAir)
    }

    func testAnExhaustBehindTheFarWallIsMovedOntoThatWall() throws {
        let exhaust = try vent(.exhaust, at: SIMD3(1, 2.2, 3.03), normal: SIMD3(0, 0, -1))
        let move = try XCTUnwrap(VentIntoRoom.move(exhaust, geometry: try room()))
        assertPosition(move.to, SIMD3(1, 2.2, 3 - standoff))
        XCTAssertEqual(move.surface, .wall)
        XCTAssertFalse(move.isFar)
    }

    func testACeilingVentAboveTheCeilingIsMovedJustUnderIt() throws {
        let above = try vent(.supply, at: SIMD3(1, 3.12, -1), normal: SIMD3(0, -1, 0))
        let move = try XCTUnwrap(VentIntoRoom.move(above, geometry: try room()))
        assertPosition(move.to, SIMD3(1, 3 - standoff, -1))
        XCTAssertEqual(move.surface, .ceiling)
        XCTAssertEqual(move.outside, [.aboveCeiling])
        XCTAssertTrue(move.isSurfaceNearby)
    }

    func testACeilingReturnWithNoMeasuredFacingIsAlsoMovedUnderTheCeiling() throws {
        let above = try vent(.returnAir, at: SIMD3(0, 3.4, 0), normal: nil)
        let move = try XCTUnwrap(VentIntoRoom.move(above, geometry: try room()))
        assertPosition(move.to, SIMD3(0, 3 - standoff, 0))
        XCTAssertEqual(move.surface, .ceiling)
        XCTAssertNil(move.vent.surfaceNormal, "no facing is invented for it")
        XCTAssertFalse(move.turned)
    }

    func testAFloorRegisterBelowTheFloorIsMovedJustOntoIt() throws {
        let under = try vent(.supply, at: SIMD3(2, -0.06, 1.5), normal: SIMD3(0, 1, 0))
        let move = try XCTUnwrap(VentIntoRoom.move(under, geometry: try room()))
        assertPosition(move.to, SIMD3(2, standoff, 1.5))
        XCTAssertEqual(move.surface, .floor)
        XCTAssertEqual(move.outside, [.belowFloor])
    }

    func testACeilingVentOutsideTheWallsIsMovedInsideThem() throws {
        let outside = try vent(.supply, at: SIMD3(5, 2.99, 0.5), normal: SIMD3(0, -1, 0))
        let move = try XCTUnwrap(VentIntoRoom.move(outside, geometry: try room()))
        XCTAssertEqual(move.outside, [.outsideWalls])
        XCTAssertEqual(move.surface, .ceiling)
        XCTAssertEqual(move.to.y, 3 - standoff, accuracy: 1e-3)
        XCTAssertLessThan(move.to.x, 4)
        XCTAssertGreaterThan(move.to.x, 3.9)
        XCTAssertEqual(move.to.z, 0.5, accuracy: 1e-3)
    }

    func testAWallVentFacingOutOfTheRoomIsTurnedToFaceIntoIt() throws {
        var backwards = try vent(.returnAir, at: SIMD3(-4.05, 1.4, 0), normal: SIMD3(-1, 0, 0))
        backwards.transform = try SpatialTransform.planeAligned(center: SIMD3(-4.05, 1.4, 0), normal: SIMD3(-1, 0, 0), widthDirection: SIMD3(0, 0, 1))
        let move = try XCTUnwrap(VentIntoRoom.move(backwards, geometry: try room()))
        XCTAssertTrue(move.turned)
        let normal = try XCTUnwrap(move.vent.surfaceNormal?.simd)
        XCTAssertGreaterThan(simd_dot(normal, SIMD3(1, 0, 0)), 0.999)
        let columns = move.vent.transform.simdMatrix.columns
        XCTAssertGreaterThan(simd_dot(SIMD3(columns.2.x, columns.2.y, columns.2.z), SIMD3(1, 0, 0)), 0.999, "the plate faces the room")
        XCTAssertGreaterThan(simd_dot(SIMD3(columns.1.x, columns.1.y, columns.1.z), SIMD3(0, 1, 0)), 0.999, "and is not turned upside down")
        assertPosition(move.to, SIMD3(-4 + standoff, 1.4, 0))
    }

    /// The airflow reads the chosen direction, so a vent turned to face the room turns its direction with it (a supply
    /// blowing down and out of the room blows down and into it), and the lean the scan measured no longer applies.
    func testATurnedVentTurnsItsChosenDirectionAndDropsItsMeasuredLean() throws {
        let down = Float(0.5).squareRoot()
        var backwards = try AirflowTestRooms.vent(.supply, at: SIMD3(-4.05, 1.4, 0), direction: SIMD3(-down, -down, 0), surfaceNormal: SIMD3(-1, 0, 0))
        backwards.transform = try SpatialTransform.planeAligned(center: SIMD3(-4.05, 1.4, 0), normal: SIMD3(-1, 0, 0), widthDirection: SIMD3(0, 0, 1))
        backwards.plateTiltDegrees = 30
        let move = try XCTUnwrap(VentIntoRoom.move(backwards, geometry: try room()))
        XCTAssertTrue(move.turned)
        let direction = try XCTUnwrap(move.vent.direction?.simd)
        assertPosition(direction, SIMD3(down, -down, 0))
        XCTAssertNil(move.vent.plateTiltDegrees)

        // Behind the wall but already facing the room: moved, not turned, so its direction and lean stay.
        var facing = try AirflowTestRooms.vent(.supply, at: SIMD3(-4.05, 1.4, 0), direction: SIMD3(down, -down, 0), surfaceNormal: SIMD3(1, 0, 0))
        facing.transform = try SpatialTransform.planeAligned(center: SIMD3(-4.05, 1.4, 0), normal: SIMD3(1, 0, 0), widthDirection: SIMD3(0, 0, 1))
        facing.plateTiltDegrees = 30
        let kept = try XCTUnwrap(VentIntoRoom.move(facing, geometry: try room()))
        XCTAssertFalse(kept.turned)
        XCTAssertEqual(kept.vent.direction, facing.direction)
        XCTAssertEqual(kept.vent.plateTiltDegrees, 30)
    }

    func testAVentInsideTheRoomIsNeverMoved() throws {
        let geometry = try room()
        let inside: [HVACAnnotation] = [
            try vent(.supply, at: SIMD3(0, 3, 0), normal: SIMD3(0, -1, 0)),
            try vent(.supply, at: SIMD3(1, 2.9, 1), normal: SIMD3(0, -1, 0)),
            try vent(.returnAir, at: SIMD3(-4, 1.2, 1), normal: SIMD3(1, 0, 0)),
            try vent(.exhaust, at: SIMD3(-4.005, 2.2, -1), normal: SIMD3(1, 0, 0)),
            try vent(.supply, at: SIMD3(2, 0.01, 1), normal: SIMD3(0, 1, 0)),
            try vent(.supply, at: SIMD3(3, 0, -2), normal: SIMD3(0, 1, 0)),
            try vent(.unknown, at: SIMD3(0, 1.5, 0), normal: nil),
        ]
        for vent in inside {
            XCTAssertNil(VentIntoRoom.move(vent, geometry: geometry), "\(vent.transform.position)")
        }
    }

    func testARoomWithNoScanLeavesItsVentsAsTheyAre() throws {
        let far = try vent(.supply, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0))
        XCTAssertNil(VentIntoRoom.move(far, geometry: nil))
        XCTAssertNil(VentIntoRoom.move(far, geometry: RoomGeometry(source: .fixture, capturedAt: AirflowTestRooms.date)))
    }

    func testAMovedVentIsInsideAndTheEstimateHasNothingLeftToMove() throws {
        let geometry = try room()
        let vents = [
            try vent(.supply, at: SIMD3(-4.02, 1.5, 0.4), normal: SIMD3(1, 0, 0)),
            try vent(.returnAir, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0)),
            try vent(.exhaust, at: SIMD3(1, 2.2, 3.06), normal: SIMD3(0, 0, -1)),
            try vent(.supply, at: SIMD3(1, 3.08, -1), normal: SIMD3(0, -1, 0)),
            try vent(.supply, at: SIMD3(2, -0.06, 1.5), normal: SIMD3(0, 1, 0)),
            try vent(.supply, at: SIMD3(5, 2.99, 0.5), normal: SIMD3(0, -1, 0)),
        ]
        XCTAssertFalse(AirflowVentPlacement.fallbackMoves(AirflowInput(geometry: geometry, hvac: vents, includeStreamlines: true)).isEmpty, "the estimate would have moved some")
        let moved = try vents.map { try XCTUnwrap(VentIntoRoom.move($0, geometry: geometry)).vent }
        for vent in moved {
            XCTAssertNil(VentIntoRoom.move(vent, geometry: geometry), "moving twice moves nothing")
        }
        XCTAssertTrue(AirflowVentPlacement.fallbackMoves(AirflowInput(geometry: geometry, hvac: moved, includeStreamlines: true)).isEmpty)
    }

    // MARK: The record

    func testTheRecordSaysEverythingAboutTheMove() throws {
        let far = try vent(.returnAir, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0))
        let move = try XCTUnwrap(VentIntoRoom.move(far, geometry: try room()))
        let record = VentMoveRecord(move: move, source: .reviewMove, at: Support.date, appBuild: "82")
        XCTAssertEqual(record.hvacID, far.id)
        XCTAssertEqual(record.ventType, .returnAir)
        XCTAssertEqual(record.source, .reviewMove)
        XCTAssertEqual(record.placementMethod, .fixture)
        XCTAssertEqual(record.from, CodableVector3(SIMD3<Float>(-6, 1.2, 1)))
        XCTAssertEqual(record.distanceMeters, Double(move.distanceMeters), accuracy: 1e-6)
        XCTAssertEqual(record.surface, .wall)
        XCTAssertEqual(record.outside, [.outsideWalls])
        XCTAssertFalse(record.surfaceNearby)
        XCTAssertTrue(record.far)
        XCTAssertEqual(record.appBuild, "82")
        XCTAssertEqual(record.outcome, .moved)

        let json = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(VentMoveLog(roomID: UUID(), records: [record])), encoding: .utf8))
        for key in ["recordedAt", "hvacID", "ventType", "source", "from", "to", "distanceMeters", "surface", "outside",
                    "surfaceDistanceMeters", "surfaceNearby", "turnedToFaceRoom", "far", "appBuild", "placementMethod", "detectionMethod", "outcome"] {
            XCTAssertTrue(json.contains("\"\(key)\""), key)
        }
        let decoded = try JSONCoding.decoder().decode(VentMoveLog.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.records, [record])
    }

    func testANearMoveIsNotFar() throws {
        let move = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, at: SIMD3(-4.3, 1.5, 0), normal: SIMD3(1, 0, 0)), geometry: try room()))
        XCTAssertFalse(VentMoveRecord(move: move, source: .cameraPlacement, at: Support.date, appBuild: "82").far)
        let farther = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, at: SIMD3(-4.6, 1.5, 0), normal: SIMD3(1, 0, 0)), geometry: try room()))
        XCTAssertTrue(VentMoveRecord(move: farther, source: .cameraPlacement, at: Support.date, appBuild: "82").far)
    }

    // MARK: Where vents are saved

    private func roomWithScan() async throws -> (InMemoryProjectStore, AnnotationEditor, UUID, UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try room(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        return (store, editor, projectID, roomID)
    }

    private func records(_ store: InMemoryProjectStore, _ projectID: UUID, _ roomID: UUID) async throws -> [VentMoveRecord] {
        try await store.loadVentMoveLog(projectID: projectID, roomID: roomID).records
    }

    func testAVentPlacedWithTheCameraOutsideTheRoomIsSavedInsideAndRecorded() async throws {
        let (store, editor, projectID, roomID) = try await roomWithScan()
        let saved = try await editor.addManualHVAC(
            type: .returnAir, transform: try Support.transform(x: -4.08, y: 1.2, z: 0), surfaceNormal: SIMD3(1, 0, 0),
            widthMeters: 0.3, heightMeters: 0.2, trackingQuality: .normal, now: Support.date
        )
        assertPosition(saved.transform.position, SIMD3(-4 + standoff, 1.2, 0))
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac
        XCTAssertEqual(stored.first?.transform, saved.transform)
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.map(\.source), [.cameraPlacement])
        XCTAssertEqual(log.first?.hvacID, saved.id)
        XCTAssertFalse(log.first?.appBuild.isEmpty ?? true)
    }

    func testAVentPlacedInsideIsSavedWhereItWasPlacedAndNothingIsRecorded() async throws {
        let (store, editor, projectID, roomID) = try await roomWithScan()
        let saved = try await editor.addManualHVAC(
            type: .supply, transform: try Support.transform(x: 1, y: 3, z: 1), surfaceNormal: SIMD3(0, -1, 0),
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date
        )
        XCTAssertEqual(saved.transform.position, SIMD3(1, 3, 1))
        let log = try await records(store, projectID, roomID)
        XCTAssertTrue(log.isEmpty)
    }

    func testAVentPlacedInReviewIn3DSaysSo() async throws {
        let (store, editor, projectID, roomID) = try await roomWithScan()
        _ = try await editor.addManualHVAC(
            type: .exhaust, transform: try Support.transform(x: 0, y: 3.1, z: 0), surfaceNormal: SIMD3(0, -1, 0),
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date, placementMethod: .roomModelTap
        )
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.map(\.source), [.reviewPlacement])
    }

    func testAVentMovedOutsideIsBroughtBackAndTheMoveSaysWhereFrom() async throws {
        let (store, editor, projectID, roomID) = try await roomWithScan()
        let saved = try await editor.addManualHVAC(
            type: .supply, transform: try Support.transform(x: 1, y: 3, z: 1), surfaceNormal: SIMD3(0, -1, 0),
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date
        )
        try await editor.relocateHVAC(id: saved.id, to: try Support.transform(x: 1, y: 3.2, z: 1), surfaceNormal: SIMD3(0, -1, 0), trackingQuality: .normal, now: Support.date, placementMethod: .roomModelTap)
        // Audit VENT-6: a few centimeters over the wall tops (a camera reading more than 10 cm above them is a higher
        // ceiling and stays where the camera measured it).
        try await editor.relocateHVAC(id: saved.id, to: try Support.transform(x: 1, y: 3.08, z: 1), surfaceNormal: SIMD3(0, -1, 0), trackingQuality: .normal, now: Support.date)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID).hvac
        XCTAssertEqual(stored.first?.transform.position.y ?? 0, 3 - standoff, accuracy: 1e-4)
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.map(\.source), [.reviewMove, .cameraMove])
    }

    func testAKeptOutlineFromTheScanAndAFoundVentSaySo() async throws {
        let (store, editor, projectID, roomID) = try await roomWithScan()
        func candidate(_ center: SIMD3<Float>) -> HVACCandidate {
            HVACCandidate(
                center: CodableVector3(center), normal: CodableVector3(SIMD3<Float>(0, -1, 0)), widthMeters: 0.6, heightMeters: 0.6,
                observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.01, meanGrilleScore: 0.7,
                firstSeen: 0, lastSeen: 3, status: .stable
            )
        }
        let score = HVACCandidateScore(total: 82, level: .high, surfaceContext: .ceiling, components: ["ceiling": 25])
        let marked = try await editor.confirmCandidate(candidate(SIMD3(1, 3.05, 1)), score: score, type: .supply, markedDuringScan: true, now: Support.date)
        let found = try await editor.confirmCandidate(candidate(SIMD3(-1, 3.05, 1)), score: score, type: .returnAir, now: Support.date)
        XCTAssertEqual(marked.transform.position.y, 3 - standoff, accuracy: 1e-4)
        XCTAssertEqual(found.transform.position.y, 3 - standoff, accuracy: 1e-4)
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.map(\.source), [.scanOutlineKept, .scanCandidateKept])
    }

    func testARoomSavedBeforeThisBuildHasItsVentsMovedInOnceWhenOpened() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try room(), projectID: projectID, roomID: roomID)
        let outside = try vent(.returnAir, at: SIMD3(-4.07, 1.2, 0), normal: SIMD3(1, 0, 0))
        let inside = try vent(.supply, at: SIMD3(0, 3, 0), normal: SIMD3(0, -1, 0))
        var annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        annotations.hvac = [outside, inside]
        try await store.saveAnnotations(annotations, projectID: projectID)

        let loaded = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(loaded.hvac.first { $0.id == outside.id }?.transform.position.x ?? 0, -4 + standoff, accuracy: 1e-4)
        XCTAssertEqual(loaded.hvac.first { $0.id == inside.id }, inside)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored, loaded)
        _ = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.map(\.source), [.roomOpened], "opened twice, recorded once")
    }

    func testARoomWithNoScanKeepsItsVentsWhenOpened() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let far = try vent(.supply, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0))
        var annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        annotations.hvac = [far]
        try await store.saveAnnotations(annotations, projectID: projectID)
        let loaded = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(loaded.hvac, [far])
        let log = try await records(store, projectID, roomID)
        XCTAssertTrue(log.isEmpty)
    }

    func testTheSameMoveOnOpenIsRecordedOnceEvenFromTwoScreens() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let move = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0)), geometry: try room()))
        let record = VentMoveRecord(move: move, source: .roomOpened, at: Support.date, appBuild: "82")
        try await store.appendVentMoves([record], projectID: projectID, roomID: roomID)
        var again = VentMoveRecord(move: move, source: .roomOpened, at: Support.date.addingTimeInterval(5), appBuild: "82")
        again.id = UUID()
        try await store.appendVentMoves([again], projectID: projectID, roomID: roomID)
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.count, 1)
    }

    // MARK: The estimate's own safety net

    func testAVentTheEstimateStillMovesIsRecordedAsEstimateFallbackOnce() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        // A scan with two walls can't tell inside from outside seen from above, so the rule leaves a vent 5 cm
        // behind one of them, and the estimate's own snap still takes it onto that wall.
        let surfaces = try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3).filter { $0.kind == .floor || abs($0.transform.position.x) > 3 }
        let twoWalls = RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)
        let facingTheWall = try vent(.supply, at: SIMD3(-4.05, 1.5, 0), normal: SIMD3(1, 0, 0))
        XCTAssertNil(VentIntoRoom.move(facingTheWall, geometry: twoWalls))
        let input = AirflowInput(geometry: twoWalls, hvac: [facingTheWall], includeStreamlines: true)
        XCTAssertEqual(AirflowVentPlacement.fallbackMoves(input).count, 1)
        await VentMoveRecording.recordEstimateFallback(input: input, store: store, projectID: projectID, roomID: roomID, now: Support.date)
        await VentMoveRecording.recordEstimateFallback(input: input, store: store, projectID: projectID, roomID: roomID, now: Support.date)
        let log = try await records(store, projectID, roomID)
        XCTAssertEqual(log.map(\.source), [.estimateFallback])
        XCTAssertEqual(log.first?.hvacID, facingTheWall.id)
    }

    // MARK: No screen says it

    func testTheEstimateNoLongerExplainsAMovedOrOutsideVent() throws {
        XCTAssertNil(AirflowVentNoteKind(rawValue: "movedOntoRoomSurface"))
        XCTAssertNil(AirflowVentNoteKind(rawValue: "noPathwayOutsideRoom"))
        for text in AppMessage.reviewVentNote.texts {
            XCTAssertFalse(text.contains("outside the room model"), text)
        }
    }

    func testAnOlderAirflowFileWithTheRetiredNotesStillReads() throws {
        let id = UUID()
        let json = """
        {"label":"Estimated Air Movement","provenance":{"method":"qualitativeJetAndDraw","estimated":true,"measured":false},
         "arrows":[],"streamlines":[],"generatedAt":"2026-10-01T00:00:00Z",
         "ventNotes":[{"hvacID":"\(id.uuidString)","kind":"movedOntoRoomSurface"},{"hvacID":"\(id.uuidString)","kind":"shortWayToOutlet"},
                      {"hvacID":"\(id.uuidString)","kind":"noPathwayOutsideRoom"}]}
        """
        let estimate = try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8))
        XCTAssertEqual(estimate.ventNotes, [AirflowVentNote(hvacID: id, kind: .shortWayToOutlet)])
        let onlyRetired = json.replacingOccurrences(of: "shortWayToOutlet", with: "movedOntoRoomSurface")
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(onlyRetired.utf8)).ventNotes)
    }

    // MARK: Export and Diagnostics

    func testTheExportHasTheRecordAndTheReadmeExplainsIt() async throws {
        let store = InMemoryProjectStore()
        let bundle = try await DemoClassroom.install(into: store, now: Support.date)
        let move = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, at: SIMD3(-6, 1.2, 1), normal: SIMD3(1, 0, 0)), geometry: try room()))
        try await store.appendVentMoves([VentMoveRecord(move: move, source: .cameraPlacement, at: Support.date, appBuild: "82")], projectID: bundle.project.id, roomID: bundle.room.id)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vent-moves-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await ProjectPackager(store: store, appVersion: "1", exportedAt: Support.date).stage(projectID: bundle.project.id, into: directory)
        let roomFolder = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("rooms"), includingPropertiesForKeys: nil).first)
        let data = try Data(contentsOf: roomFolder.appendingPathComponent(VentMoveLog.fileName))
        let log = try JSONCoding.decoder().decode(VentMoveLog.self, from: data)
        XCTAssertEqual(log.records.map(\.source), [.cameraPlacement])
        let readme = try String(contentsOf: directory.appendingPathComponent("README.txt"), encoding: .utf8)
        XCTAssertTrue(readme.contains(VentMoveLog.fileName))
        XCTAssertTrue(readme.contains("VENTS MOVED INTO THE ROOM"))
        XCTAssertFalse(readme.contains("movedOntoRoomSurface"))
        XCTAssertFalse(readme.contains("\u{2014}"))
    }

    func testDiagnosticsCountsTheMovesByWhereTheyCameFrom() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let other = try await store.createRoom(projectID: projectID, name: "Room 215")
        let near = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, at: SIMD3(-4.02, 1.5, 0), normal: SIMD3(1, 0, 0)), geometry: try room()))
        let far = try XCTUnwrap(VentIntoRoom.move(try vent(.supply, at: SIMD3(-6, 1.5, 0), normal: SIMD3(1, 0, 0)), geometry: try room()))
        try await store.appendVentMoves([
            VentMoveRecord(move: near, source: .cameraPlacement, at: Support.date, appBuild: "82"),
            VentMoveRecord(move: far, source: .roomOpened, at: Support.date, appBuild: "82"),
        ], projectID: projectID, roomID: roomID)
        try await store.appendVentMoves([VentMoveRecord(move: far, source: .cameraPlacement, at: Support.date, appBuild: "82")], projectID: projectID, roomID: other.id)
        let counts = await VentMoveRecording.counts(store: store)
        XCTAssertEqual(counts.total, 3)
        XCTAssertEqual(counts.far, 2)
        XCTAssertEqual(counts.bySource.map(\.source), [.cameraPlacement, .roomOpened], "most first")
        XCTAssertEqual(counts.bySource.map(\.count), [2, 1])
        for text in AppMessage.settingsVentsMovedIn.texts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
        XCTAssertEqual(AppMessage.settingsVentsMovedIn.kind, .information)
    }
}
