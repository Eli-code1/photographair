import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b111 (the owner, 2026-11-18: "can you detect tilted vents from the detection? if so sure why not ... If it
/// only shows up when you add one manually don't do it"). A vent the scan found keeps the lean its measured facing
/// shows from the surface it lies on, when that lean is more than 15 degrees, rounded to whole degrees. The plate is
/// drawn with that tilt; a vent placed by hand has none.
final class TiltedVentTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let demo = DemoClassroom.make(now: Date(timeIntervalSince1970: 0))
    private var eastX: Float { demo.geometry.boundsMax?.x ?? .nan }
    private var ceilingY: Float { demo.geometry.ceilingY ?? .nan }
    private let intoRoomFromEast = SIMD3<Float>(-1, 0, 0)
    private let down = SIMD3<Float>(0, -1, 0)

    /// `surface` turned `degrees` toward `toward` (both unit, at a right angle).
    private func leaning(_ surface: SIMD3<Float>, toward: SIMD3<Float>, degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        return simd_normalize(cos(angle) * surface + sin(angle) * toward)
    }

    private func degrees(between a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b))))) * 180 / .pi
    }

    private func localZ(_ transform: SpatialTransform) -> SIMD3<Float> {
        let column = transform.simdMatrix.columns.2
        return SIMD3(column.x, column.y, column.z)
    }

    private func vent(at position: SIMD3<Float>, normal: SIMD3<Float>, tilt: Int? = nil, type: HVACType = .returnAir, method: DetectionMethod = .visionAutomatic) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type,
            transform: try SpatialTransform.planeAligned(center: position, normal: normal),
            widthMeters: 0.6, heightMeters: 0.3,
            surfaceNormal: CodableVector3(normal),
            detectionMethod: method, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true),
            plateTiltDegrees: tilt
        )
    }

    private func wallTilt(_ lean: Float) -> Int? {
        let normal = leaning(intoRoomFromEast, toward: down, degrees: lean)
        return VentSurfaceSnap.measuredTiltDegrees(
            transform: (try? SpatialTransform.planeAligned(center: SIMD3(eastX - 0.03, 2.4, -2), normal: normal)) ?? .identity,
            measuredNormal: normal, geometry: demo.geometry
        )
    }

    // MARK: The saved record

    func testAnOlderVentFileReadsAsFlat() throws {
        let flat = try vent(at: SIMD3(eastX, 2.4, -2), normal: intoRoomFromEast)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(flat)) as? [String: Any])
        object.removeValue(forKey: "plateTiltDegrees")
        let decoded = try JSONCoding.decoder().decode(HVACAnnotation.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.plateTiltDegrees)
        XCTAssertEqual(decoded, flat)
    }

    func testTheTiltRoundTripsAndIsLeftOutWhenNil() throws {
        let tilted = try vent(at: SIMD3(eastX, 2.4, -2), normal: leaning(intoRoomFromEast, toward: down, degrees: 30), tilt: 30)
        let data = try JSONCoding.encoder().encode(tilted)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"plateTiltDegrees\" : 30"))
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACAnnotation.self, from: data).plateTiltDegrees, 30)
        var flat = tilted
        flat.plateTiltDegrees = nil
        XCTAssertFalse(String(decoding: try JSONCoding.encoder().encode(flat), as: UTF8.self).contains("plateTiltDegrees"))
    }

    // MARK: The tilt from the measured lean

    func testAWallVentLeaningMoreThan15DegreesGetsItsTilt() {
        XCTAssertEqual(wallTilt(30), 30)
        XCTAssertEqual(wallTilt(16.4), 16, "rounded to whole degrees")
        XCTAssertEqual(wallTilt(34.6), 35)
    }

    func testUnder15DegreesStaysFlat() {
        XCTAssertNil(wallTilt(0))
        XCTAssertNil(wallTilt(10))
        XCTAssertNil(wallTilt(14.9))
    }

    func testACeilingVentGetsItsTilt() throws {
        let normal = leaning(down, toward: SIMD3(1, 0, 0), degrees: 25)
        let tilt = VentSurfaceSnap.measuredTiltDegrees(transform: try SpatialTransform(translation: SIMD3(0.5, ceilingY - 0.03, 0.5)), measuredNormal: normal, geometry: demo.geometry)
        XCTAssertEqual(tilt, 25)
    }

    func testASoffitVentAt45DegreesGetsATiltOf45() throws {
        // At the line where the east wall meets the ceiling, facing halfway between into the room and down.
        let normal = leaning(intoRoomFromEast, toward: down, degrees: 45)
        let tilt = VentSurfaceSnap.measuredTiltDegrees(transform: try SpatialTransform(translation: SIMD3(eastX - 0.1, ceilingY - 0.1, -1)), measuredNormal: normal, geometry: demo.geometry)
        XCTAssertEqual(tilt, 45)
    }

    func testWithoutARoomModelThereIsNoSurfaceToLeanFrom() throws {
        let normal = leaning(intoRoomFromEast, toward: down, degrees: 30)
        XCTAssertNil(VentSurfaceSnap.measuredTiltDegrees(transform: try SpatialTransform(translation: SIMD3(eastX, 2.4, -2)), measuredNormal: normal, geometry: nil))
        XCTAssertNil(VentSurfaceSnap.measuredTiltDegrees(transform: try SpatialTransform(translation: SIMD3(eastX, 2.4, -2)), measuredNormal: nil, geometry: demo.geometry))
    }

    // MARK: Saving: the scan's vents only

    private func storeWithTheDemoRoom() async throws -> (InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(demo.geometry, projectID: projectID, roomID: roomID)
        return (store, projectID, roomID)
    }

    private func candidate(normal: SIMD3<Float>) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: eastX - 0.03, y: 2.4, z: -2), normal: CodableVector3(normal),
            widthMeters: 0.6, heightMeters: 0.3, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable
        )
    }

    func testAVentTheScanFoundIsSavedWithItsMeasuredTilt() async throws {
        let (store, projectID, roomID) = try await storeWithTheDemoRoom()
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let score = HVACCandidateScore(total: 85, level: .high, surfaceContext: .upperWall)
        let tilted = try await editor.confirmCandidate(candidate(normal: leaning(intoRoomFromEast, toward: down, degrees: 30)), score: score, type: .returnAir, now: Support.date)
        XCTAssertEqual(tilted.plateTiltDegrees, 30)
        let flat = try await editor.confirmCandidate(candidate(normal: leaning(intoRoomFromEast, toward: down, degrees: 10)), score: score, type: .returnAir, now: Support.date)
        XCTAssertNil(flat.plateTiltDegrees)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.hvac.map(\.plateTiltDegrees), [30, nil])
    }

    func testAVentTheScanFoundInARoomWithoutAModelHasNoTilt() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let saved = try await editor.confirmCandidate(candidate(normal: leaning(intoRoomFromEast, toward: down, degrees: 30)), score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .upperWall), type: .returnAir, now: Support.date)
        XCTAssertNil(saved.plateTiltDegrees)
    }

    func testAVentPlacedByHandHasNoTilt() async throws {
        let (store, projectID, roomID) = try await storeWithTheDemoRoom()
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        // A raycast on a register's louvers leans 30 degrees, and still nothing is tilted.
        let normal = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let saved = try await editor.addManualHVAC(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(eastX - 0.03, 2.4, -2), normal: normal), surfaceNormal: normal,
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: Support.date
        )
        XCTAssertNil(saved.plateTiltDegrees)
    }

    func testMovingAScanVentByHandDropsItsTilt() async throws {
        let (store, projectID, roomID) = try await storeWithTheDemoRoom()
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let tilted = try await editor.confirmCandidate(candidate(normal: leaning(intoRoomFromEast, toward: down, degrees: 30)), score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .upperWall), type: .returnAir, now: Support.date)
        XCTAssertEqual(tilted.plateTiltDegrees, 30)
        try await editor.relocateHVAC(id: tilted.id, to: try SpatialTransform.planeAligned(center: SIMD3(eastX, 1.2, -1.5), normal: intoRoomFromEast), surfaceNormal: intoRoomFromEast, trackingQuality: .normal, now: Support.date)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertNil(stored.hvac.first?.plateTiltDegrees)
    }

    // MARK: Drawing

    func testATiltedVentIsDrawnTiltedAndNeverInsideItsWall() throws {
        let measured = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilted = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: measured, tilt: 30)
        let drawn = VentSurfaceSnap.drawnTransform(for: tilted, geometry: demo.geometry)
        let face = localZ(drawn)
        XCTAssertEqual(degrees(between: face, intoRoomFromEast), 30, accuracy: 0.1, "the plate leans 30 degrees from the wall")
        XCTAssertLessThan(degrees(between: face, measured), 0.5, "the way the measurement leans")
        // Every corner of the plate is on the room side of the wall.
        let matrix = drawn.simdMatrix
        for (x, y) in [(-0.3, -0.15), (0.3, -0.15), (0.3, 0.15), (-0.3, 0.15)] as [(Float, Float)] {
            let corner = matrix * SIMD4<Float>(x, y, 0, 1)
            XCTAssertLessThanOrEqual(corner.x, eastX + 1e-4, "corner (\(x), \(y)) is not behind the wall")
        }
        XCTAssertNil(VentSurfaceSnap.note(for: tilted, geometry: demo.geometry), "no Shown flat note when the tilt is drawn")
        XCTAssertEqual(VentSurfaceSnap.pose(for: tilted, geometry: demo.geometry)?.tiltDegrees, 30)
    }

    func testAVentWithoutATiltIsStillDrawnFlat() throws {
        let leaningVent = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: leaning(intoRoomFromEast, toward: down, degrees: 30), method: .manual)
        let face = localZ(VentSurfaceSnap.drawnTransform(for: leaningVent, geometry: demo.geometry))
        XCTAssertLessThan(degrees(between: face, intoRoomFromEast), 0.1)
        XCTAssertEqual(VentSurfaceSnap.note(for: leaningVent, geometry: demo.geometry), "Shown flat on the wall")
    }

    func testATiltedCeilingVentIsDrawnTilted() throws {
        let measured = leaning(down, toward: SIMD3(1, 0, 0), degrees: 25)
        let tilted = try vent(at: SIMD3(0.5, ceilingY - 0.03, 0.5), normal: measured, tilt: 25, type: .supply)
        let drawn = VentSurfaceSnap.drawnTransform(for: tilted, geometry: demo.geometry)
        XCTAssertEqual(degrees(between: localZ(drawn), down), 25, accuracy: 0.1)
        let matrix = drawn.simdMatrix
        for (x, y) in [(-0.3, -0.15), (0.3, -0.15), (0.3, 0.15), (-0.3, 0.15)] as [(Float, Float)] {
            XCTAssertLessThanOrEqual((matrix * SIMD4<Float>(x, y, 0, 1)).y, ceilingY + 1e-4, "not above the ceiling")
        }
    }

    // MARK: The direction control and the airflow estimate

    func testTheDirectionControlIsBuiltOnTheTiltedPlate() throws {
        let measured = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilted = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: measured, tilt: 30, type: .supply)
        var form = VentDirectionForm(vent: tilted, geometry: demo.geometry)
        XCTAssertEqual(form.frame.surface, .wall)
        XCTAssertLessThan(degrees(between: form.frame.normal, measured), 0.5, "straight out of the slanted grate")
        XCTAssertFalse(form.isFromMeasurement, "the lean is the plate's own, not a choice")
        XCTAssertEqual(form.selection, .choice(.notSure, side: nil))
        form.choose(.straightOut)
        let direction = try XCTUnwrap(form.applied(to: tilted).direction?.simd)
        XCTAssertLessThan(degrees(between: direction, measured), 0.5)
    }

    func testTheAirflowEstimateLeavesThePlateStraightOut() throws {
        let measured = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilted = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: measured, tilt: 30, type: .supply)
        let plate = localZ(VentSurfaceSnap.drawnTransform(for: tilted, geometry: demo.geometry))
        let directions = AirflowVents.dischargeDirections(for: tilted)
        XCTAssertEqual(directions.count, 1)
        XCTAssertLessThan(degrees(between: directions[0], plate), 0.5)
        XCTAssertLessThan(degrees(between: AirflowVentFace(tilted).normal, plate), 0.5)
    }

    // MARK: Export

    func testTheExportCarriesTheTiltOnlyWhenThereIsOne() throws {
        let tilted = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: leaning(intoRoomFromEast, toward: down, degrees: 30), tilt: 30)
        let text = String(decoding: try JSONCoding.encoder().encode(ExportHVAC(tilted)), as: UTF8.self)
        XCTAssertTrue(text.contains("\"plateTiltDegrees\" : 30"), text)
        var flat = tilted
        flat.plateTiltDegrees = nil
        XCTAssertFalse(String(decoding: try JSONCoding.encoder().encode(ExportHVAC(flat)), as: UTF8.self).contains("plateTiltDegrees"))
    }

    func testTheAnnotatedModelDrawsTheTiltedPlateAndSaysSo() throws {
        let measured = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilted = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: measured, tilt: 30)
        let annotations = RoomAnnotations(roomID: demo.room.id, hvac: [tilted])
        let scene = AnnotatedRoomSceneBuilder.scene(room: demo.room, geometry: demo.geometry, annotations: annotations, appVersion: "1.0-test", exportedAt: Date(timeIntervalSince1970: 0))
        let node = try XCTUnwrap(scene.children.first { $0.name == "Vents" }?.children.first)
        let column = node.transform.columns.2
        XCTAssertEqual(degrees(between: SIMD3(column.x, column.y, column.z), intoRoomFromEast), 30, accuracy: 0.5)
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "plateTiltDegrees", value: "30")), "\(node.attributes)")
        var flat = tilted
        flat.plateTiltDegrees = nil
        let flatScene = AnnotatedRoomSceneBuilder.scene(room: demo.room, geometry: demo.geometry, annotations: RoomAnnotations(roomID: demo.room.id, hvac: [flat]), appVersion: "1.0-test", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(try XCTUnwrap(flatScene.children.first { $0.name == "Vents" }?.children.first).attributes.contains { $0.name == "plateTiltDegrees" })
    }
}
