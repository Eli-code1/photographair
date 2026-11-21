import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b115 (the owner, 2026-11-19, of a supply he kept that Review in 3D laid flat on the floor: "Its kinda on the
/// wall at a slant, look at the picture carefully"). A vent low on a wall whose face slants back from it (a kick box,
/// a heater cover) is saved on that wall's foot at its measured slant, when the slant comes from a plane fit through
/// four corners. A floor register stays flat on the floor, as before.
///
/// A made-up room 4 by 3 by 2.5 m (walls at x = -2 and 2, z = -1.5 and 1.5, the floor at y = 0); the owner's rooms
/// never enter the repository. The kick box stands against the wall at x = -2: its grille, 0.25 by 0.10 m, is 0.16 m
/// out from the wall and 0.09 m above the floor, and faces into the room (+x) and partly up.
final class SlantedLowVentTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let intoRoom = SIMD3<Float>(1, 0, 0)
    private let up = SIMD3<Float>(0, 1, 0)
    private let kickBoxCenter = SIMD3<Float>(-1.84, 0.09, 0.4)
    private let wallX: Float = -2

    private func room() throws -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date)
    }

    private func westWall(_ geometry: RoomGeometry) throws -> RoomSurface {
        try XCTUnwrap(geometry.surfaces.first { $0.kind == .wall && abs($0.transform.position.x - wallX) < 0.01 })
    }

    private func rules() throws -> HVACCandidateRoomRules {
        try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
    }

    /// Into the room from the west wall, turned `degrees` up: the face slants that far back from the wall.
    private func slanted(_ degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        return simd_normalize(cos(angle) * intoRoom + sin(angle) * up)
    }

    private func degrees(between a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b))))) * 180 / .pi
    }

    private func localZ(_ transform: SpatialTransform) -> SIMD3<Float> {
        let column = transform.simdMatrix.columns.2
        return SIMD3(column.x, column.y, column.z)
    }

    private enum Measured { case atItsCorners, onACenterHit }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, measured: Measured = .atItsCorners, width: Float = 0.25, height: Float = 0.10) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 14, positionSpreadMeters: 0.03,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 0, y: 0, z: 1)
        )
        if measured == .onACenterHit {
            made.boxSource = .detectorPlane
            made.seenByDetector = 6
            made.centerHitSightings = 6
        }
        return made
    }

    private func place(of candidate: HVACCandidate, file: StaticString = #filePath, line: UInt = #line) throws -> HVACCandidatePlace {
        guard case .kept(let place) = try rules().verdict(for: candidate) else {
            XCTFail("kept", file: file, line: line)
            throw XCTSkip("not kept")
        }
        return place
    }

    private func assertFlatOnTheFloor(_ candidate: HVACCandidate, _ message: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let place = try place(of: candidate, file: file, line: line)
        XCTAssertEqual(place.surface, .floor, message, file: file, line: line)
        XCTAssertEqual(place.normal.simd, up, message, file: file, line: line)
    }

    private func saved(_ candidate: HVACCandidate) async throws -> HVACAnnotation {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try room(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        // As the list and the kept marks save it: the candidate the room rules kept.
        let kept = try XCTUnwrap(HVACCandidateSelection.select([candidate], geometry: try room()).kept.first)
        return try await editor.confirmCandidate(kept, score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .lowerWall), type: .supply, now: Support.date)
    }

    // MARK: The slanted kick box keeps its slant on its wall

    func testASlantedVentLowOnAWallIsKeptOnThatWallWithItsMeasuredFacing() throws {
        let geometry = try room()
        let wall = try westWall(geometry)
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
        for tilt: Float in [30, 45, 60] {
            let measured = slanted(tilt)
            guard case .kept(let place) = rules.verdict(for: candidate(at: kickBoxCenter, normal: measured)) else { return XCTFail("kept") }
            XCTAssertEqual(place.surface, .wall(wall.id), "\(tilt) degrees from the wall")
            XCTAssertLessThan(degrees(between: place.normal.simd, measured), 0.01, "\(tilt) degrees: the measured facing is kept")
        }
    }

    func testTheSelectionKeepsTheSlant() throws {
        let measured = slanted(45)
        let kept = try XCTUnwrap(HVACCandidateSelection.select([candidate(at: kickBoxCenter, normal: measured)], geometry: try room()).kept.first)
        XCTAssertLessThan(degrees(between: kept.normal.simd, measured), 0.01)
    }

    func testItIsSavedWithItsTiltFromTheWall() async throws {
        for tilt in [30, 45, 60] {
            let measured = slanted(Float(tilt))
            let vent = try await saved(candidate(at: kickBoxCenter, normal: measured))
            XCTAssertEqual(vent.plateTiltDegrees, tilt, "\(tilt) degrees from the wall")
            XCTAssertLessThan(degrees(between: try XCTUnwrap(vent.surfaceNormal?.simd), measured), 0.01)
        }
    }

    func testItIsDrawnTiltedOnTheWallsFootAndNeverInsideTheWallOrFloor() async throws {
        let geometry = try room()
        for tilt in [30, 45, 60] {
            let measured = slanted(Float(tilt))
            let vent = try await saved(candidate(at: kickBoxCenter, normal: measured))
            let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: geometry))
            XCTAssertEqual(pose.surface, .wall, "\(tilt): on the wall's foot")
            XCTAssertEqual(pose.tiltDegrees, tilt)
            XCTAssertLessThan(degrees(between: pose.plateNormal, measured), 0.5, "\(tilt): the plate faces the measurement")
            XCTAssertLessThan(degrees(between: localZ(pose.transform), measured), 0.5)
            XCTAssertNil(VentSurfaceSnap.note(for: vent, geometry: geometry), "no Shown flat note")
            let matrix = pose.transform.simdMatrix
            for (x, y) in [(-0.125, -0.05), (0.125, -0.05), (0.125, 0.05), (-0.125, 0.05)] as [(Float, Float)] {
                let corner = matrix * SIMD4<Float>(x, y, 0, 1)
                XCTAssertGreaterThanOrEqual(corner.x, wallX - 1e-4, "\(tilt): corner (\(x), \(y)) is not behind the wall")
                XCTAssertGreaterThanOrEqual(corner.y, -1e-4, "\(tilt): corner (\(x), \(y)) is not under the floor")
            }
        }
    }

    func testTheDirectionControlAndTheExportFollowTheSlantedPlate() async throws {
        let geometry = try room()
        let measured = slanted(45)
        let vent = try await saved(candidate(at: kickBoxCenter, normal: measured))
        let form = VentDirectionForm(vent: vent, geometry: geometry)
        XCTAssertEqual(form.frame.surface, .wall)
        XCTAssertLessThan(degrees(between: form.frame.normal, measured), 0.5, "straight out of the slanted grille")
        XCTAssertFalse(form.isFromMeasurement)

        let room = RoomRecord(projectID: UUID(), name: "Made-up room", createdAt: Support.date, updatedAt: Support.date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id, hvac: [vent]), appVersion: "1.0-test", exportedAt: Support.date)
        let node = try XCTUnwrap(scene.children.first { $0.name == "Vents" }?.children.first)
        XCTAssertEqual(node.transform, VentSurfaceSnap.drawnTransform(for: vent, geometry: geometry).simdMatrix, "the pose Review in 3D draws")
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "poseIs", value: "tilted on its wall as the scan measured it")), "\(node.attributes)")
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "plateTiltDegrees", value: "45")), "\(node.attributes)")
    }

    // MARK: What stays flat on the floor, as before

    /// A center hit on the louvers of a floor register at the foot of a wall reads partly sideways. It is not a
    /// plane fit through four corners, so the register lies flat on the floor as before.
    func testAFloorRegisterAtTheWallFootWithACenterHitStaysFlat() async throws {
        let register = candidate(at: SIMD3(-1.9, 0.06, -0.3), normal: slanted(37), measured: .onACenterHit, width: 0.30, height: 0.10)
        try assertFlatOnTheFloor(register, "a center hit reading sideways")
        let vent = try await saved(register)
        XCTAssertNil(vent.plateTiltDegrees)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: try room()))
        XCTAssertEqual(pose.surface, .floor)
        XCTAssertNil(pose.tiltDegrees)
        XCTAssertLessThan(degrees(between: localZ(pose.transform), up), 0.1)
    }

    /// A floor register measured well at its corners faces straight up, or within b111's 15 degrees of it: flat.
    func testAFloorRegisterWithAGoodFitStaysFlat() async throws {
        for lean: Float in [0, 8, 15.3] {
            let normal = simd_normalize(cos(lean * .pi / 180) * up + sin(lean * .pi / 180) * intoRoom)
            let register = candidate(at: SIMD3(-1.85, 0.02, -0.3), normal: normal, width: 0.30, height: 0.10)
            try assertFlatOnTheFloor(register, "\(lean) degrees from straight up")
            let vent = try await saved(register)
            XCTAssertNil(vent.plateTiltDegrees, "\(lean) degrees from straight up")
        }
    }

    /// No wall nearby: whatever its lean, a vent in the middle of the floor lies flat on it.
    func testAVentInTheMiddleOfTheFloorStaysFlat() async throws {
        let register = candidate(at: SIMD3(0.3, 0.05, 0.2), normal: slanted(45), width: 0.30, height: 0.10)
        try assertFlatOnTheFloor(register, "the middle of the floor")
        let vent = try await saved(register)
        XCTAssertNil(vent.plateTiltDegrees)
    }

    /// The lean must point out of the wall into the room: one along the wall is not a slant out of it.
    func testALeanAlongTheWallIsNotASlantOutOfIt() throws {
        let alongTheWall = simd_normalize(SIMD3<Float>(0, 1, 1))
        try assertFlatOnTheFloor(candidate(at: kickBoxCenter, normal: alongTheWall), "leaning along the wall")
    }

    /// A grille flush with the wall that reads a lean would reach behind the wall if it really slanted, and one on the
    /// floor would reach under the floor: neither is a slanted face, so each is placed as before.
    func testAGrilleThatWouldReachThroughTheWallOrFloorIsNotASlantedFace() throws {
        let flush = candidate(at: SIMD3(wallX + 0.002, 0.11, 0.4), normal: slanted(20), width: 0.31, height: 0.10)
        let place = try place(of: flush)
        XCTAssertLessThan(degrees(between: place.normal.simd, intoRoom), 0.01, "on its wall with the wall's facing, as before")
        let onTheFloor = candidate(at: SIMD3(-1.84, 0.02, 0.4), normal: slanted(60), width: 0.30, height: 0.10)
        try assertFlatOnTheFloor(onTheFloor, "a register on the floor reading a slant")
    }

    // MARK: Vents saved before stay as they are

    private func savedVent(normal: SIMD3<Float>, tilt: Int? = nil) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform.planeAligned(center: kickBoxCenter, normal: normal),
            widthMeters: 0.25, heightMeters: 0.10,
            surfaceNormal: CodableVector3(normal),
            detectionMethod: .visionAutomatic, userConfirmed: true,
            createdAt: Support.date, updatedAt: Support.date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userConfirmed, detectionMethod: .manual, estimated: false),
            plateTiltDegrees: tilt
        )
    }

    func testAVentSavedFlatOnTheFloorBeforeIsStillDrawnFlatOnTheFloor() throws {
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: try savedVent(normal: up), geometry: try room()))
        XCTAssertEqual(pose.surface, .floor)
        XCTAssertNil(pose.tiltDegrees)
    }

    /// A vent with no saved tilt (placed by hand, its placement ray leaning) is drawn as it was before this task.
    func testAVentWithoutATiltIsDrawnAsBefore() throws {
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: try savedVent(normal: slanted(50)), geometry: try room()))
        XCTAssertEqual(pose.surface, .floor, "the old snap: the floor is nearer in angle, the wall too far")
        XCTAssertNil(pose.tiltDegrees)
    }
}
