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
        // Fix round 2 (review finding 3): rounded first, so a saved tilt is always 16 or more.
        XCTAssertNil(wallTilt(15.3))
        XCTAssertEqual(wallTilt(15.6), 16)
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

    // MARK: Fix round 1: only a plane fit through four corners gives a tilt

    /// The ruling (the owner wants vents to "just work"; a flat grille drawn tilted would look wrong): a detector box
    /// laid on the plane of its single center hit can read the louvers, so it never gives a tilt.
    private func candidate(normal: SIMD3<Float>, boxSource: HVACBoxSource?, seenByDetector: Int, centerHits: Int?) -> HVACCandidate {
        var made = candidate(normal: normal)
        made.boxSource = boxSource
        made.seenByDetector = seenByDetector
        made.centerHitSightings = centerHits
        return made
    }

    private func savedTilt(of candidate: HVACCandidate) async throws -> Int? {
        let (store, projectID, roomID) = try await storeWithTheDemoRoom()
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        return try await editor.confirmCandidate(candidate, score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .upperWall), type: .returnAir, now: Support.date).plateTiltDegrees
    }

    func testADetectorBoxLaidOnItsCenterHitStaysFlat() async throws {
        let leaning = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilt = try await savedTilt(of: candidate(normal: leaning, boxSource: .detectorPlane, seenByDetector: 6, centerHits: 6))
        XCTAssertNil(tilt)
    }

    func testOneCenterHitAmongCornerSightingsKeepsItFlat() async throws {
        let leaning = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilt = try await savedTilt(of: candidate(normal: leaning, boxSource: .rectangle, seenByDetector: 6, centerHits: 1))
        XCTAssertNil(tilt, "its mean facing has a center hit in it")
    }

    func testDetectorBoxesMeasuredAtTheirCornersGiveTheTilt() async throws {
        let leaning = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilt = try await savedTilt(of: candidate(normal: leaning, boxSource: .rectangle, seenByDetector: 6, centerHits: 0))
        XCTAssertEqual(tilt, 30)
    }

    func testAnOlderCandidateThatDoesNotSayHowItsBoxesWereMeasuredStaysFlat() async throws {
        let leaning = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let noCount = try await savedTilt(of: candidate(normal: leaning, boxSource: .rectangle, seenByDetector: 6, centerHits: nil))
        XCTAssertNil(noCount)
        let noSource = try await savedTilt(of: candidate(normal: leaning, boxSource: nil, seenByDetector: 3, centerHits: nil))
        XCTAssertNil(noSource)
    }

    func testTheRectangleSearchsOwnCandidateIsMeasuredAtItsCorners() {
        XCTAssertTrue(candidate(normal: intoRoomFromEast).isMeasuredAtItsCorners)
        XCTAssertFalse(candidate(normal: intoRoomFromEast, boxSource: .detectorPlane, seenByDetector: 1, centerHits: 1).isMeasuredAtItsCorners)
    }

    private func observation(boxSource: HVACBoxSource?, timestamp: TimeInterval) -> HVACWorldObservation {
        var made = HVACWorldObservation(
            center: SIMD3(0.5, 0.0, -1.6), normal: SIMD3(0, 1, 0), widthMeters: 0.3, heightMeters: 0.18,
            planeFitErrorMeters: 0.002, visionConfidence: 0.9, timestamp: timestamp, widthDirection: SIMD3(1, 0, 0)
        )
        made.boxSource = boxSource
        made.source = boxSource == nil ? .rectangle : .detector
        return made
    }

    func testTheTrackerCountsTheCenterHitsAndTheFileKeepsThem() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(boxSource: nil, timestamp: 0))
        tracker.ingest(observation(boxSource: .detectorPlane, timestamp: 1))
        tracker.ingest(observation(boxSource: .rectangle, timestamp: 2))
        tracker.ingest(observation(boxSource: .rectangle, timestamp: 3))
        let mixed = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(mixed.centerHitSightings, 1)
        let decoded = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONCoding.encoder().encode(mixed))
        XCTAssertEqual(decoded.centerHitSightings, 1)

        var tight = HVACCandidateTracker()
        tight.ingest(observation(boxSource: .rectangle, timestamp: 0))
        let corners = try XCTUnwrap(tight.candidates.first)
        XCTAssertEqual(corners.centerHitSightings, 0, "written as 0, so a file says the detector's boxes were all measured at their corners")
        let cornersObject = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(corners)) as? [String: Any])
        XCTAssertEqual(cornersObject["centerHitSightings"] as? Int, 0)

        var rectanglesOnly = HVACCandidateTracker()
        rectanglesOnly.ingest(observation(boxSource: nil, timestamp: 0))
        let plain = try XCTUnwrap(rectanglesOnly.candidates.first)
        XCTAssertNil(plain.centerHitSightings, "the detector never saw it")
        let plainObject = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(plain)) as? [String: Any])
        XCTAssertNil(plainObject["centerHitSightings"])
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

    private func exportedVent(_ vent: HVACAnnotation) throws -> USDNode {
        let annotations = RoomAnnotations(roomID: demo.room.id, hvac: [vent])
        let scene = AnnotatedRoomSceneBuilder.scene(room: demo.room, geometry: demo.geometry, annotations: annotations, appVersion: "1.0-test", exportedAt: Date(timeIntervalSince1970: 0))
        return try XCTUnwrap(scene.children.first { $0.name == "Vents" }?.children.first)
    }

    /// Fix round 2 (review finding 1): the export draws a vent exactly as Review in 3D does.
    func testTheAnnotatedModelDrawsTheTiltedPlateAsReviewDoesAndSaysSo() throws {
        let measured = leaning(intoRoomFromEast, toward: down, degrees: 30)
        let tilted = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: measured, tilt: 30)
        let node = try exportedVent(tilted)
        XCTAssertEqual(node.transform, VentSurfaceSnap.drawnTransform(for: tilted, geometry: demo.geometry).simdMatrix, "the pose Review in 3D draws")
        let column = node.transform.columns.2
        XCTAssertEqual(degrees(between: SIMD3(column.x, column.y, column.z), intoRoomFromEast), 30, accuracy: 0.5)
        for (x, y) in [(-0.3, -0.15), (0.3, -0.15), (0.3, 0.15), (-0.3, 0.15)] as [(Float, Float)] {
            XCTAssertLessThanOrEqual((node.transform * SIMD4<Float>(x, y, 0, 1)).x, eastX + 1e-4, "the back edge rests on the wall, not in it")
        }
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "plateTiltDegrees", value: "30")), "\(node.attributes)")
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "poseIs", value: "tilted on its wall as the scan measured it")), "\(node.attributes)")
    }

    func testTheAnnotatedModelDrawsAHandPlacedLeaningVentFlat() throws {
        // A placement ray on the louvers: the stored pose leans 30 degrees, and nothing is tilted.
        let leaningVent = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: leaning(intoRoomFromEast, toward: down, degrees: 30), method: .manual)
        let node = try exportedVent(leaningVent)
        let column = node.transform.columns.2
        XCTAssertLessThan(degrees(between: SIMD3(column.x, column.y, column.z), intoRoomFromEast), 0.1, "flat on the wall, as Review draws it")
        XCTAssertFalse(node.attributes.contains { $0.name == "plateTiltDegrees" })
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "poseIs", value: "flat on its wall")), "\(node.attributes)")
    }

    func testAVentOnNoSurfaceIsDrawnAtItsRecordedPose() throws {
        let floating = try vent(at: SIMD3(0, 1.5, 0), normal: leaning(intoRoomFromEast, toward: down, degrees: 30), method: .manual)
        let node = try exportedVent(floating)
        XCTAssertEqual(node.transform, floating.transform.simdMatrix)
        XCTAssertTrue(node.attributes.contains(USDAttribute(name: "poseIs", value: "recorded")), "\(node.attributes)")
    }

    // MARK: Fix round 2: the drawing follows the measurement against today's room model

    /// Review finding 4: after a rescan turns the wall, the tilt is drawn only while the measurement still leans
    /// more than 15 degrees from it, and the plate then faces the measurement itself.
    func testAfterARescanTheTiltIsDrawnOnlyWhileTheMeasurementStillLeans() throws {
        let nearlyFlat = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: leaning(intoRoomFromEast, toward: down, degrees: 5), tilt: 30)
        XCTAssertNil(VentSurfaceSnap.pose(for: nearlyFlat, geometry: demo.geometry)?.tiltDegrees)
        XCTAssertLessThan(degrees(between: localZ(VentSurfaceSnap.drawnTransform(for: nearlyFlat, geometry: demo.geometry)), intoRoomFromEast), 0.1)
        XCTAssertEqual(VentSurfaceSnap.note(for: nearlyFlat, geometry: demo.geometry), "Shown flat on the wall")

        let measured = leaning(intoRoomFromEast, toward: down, degrees: 25)
        let moved = try vent(at: SIMD3(eastX - 0.03, 2.4, -2), normal: measured, tilt: 30)
        XCTAssertLessThan(degrees(between: localZ(VentSurfaceSnap.drawnTransform(for: moved, geometry: demo.geometry)), measured), 0.1, "the plate faces the measurement")
    }

    // MARK: Fix round 2: the direction control keeps the surface the plate lies on

    /// Review finding 6: a soffit plate laid on the wall and tilted 45 degrees keeps the wall's choices.
    func testASoffitTiltedFromTheWallKeepsTheWallsChoices() throws {
        let measured = leaning(intoRoomFromEast, toward: down, degrees: 45)
        let soffit = try vent(at: SIMD3(eastX - 0.1, ceilingY - 0.1, -1), normal: measured, tilt: 45, type: .supply)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: soffit, geometry: demo.geometry))
        let form = VentDirectionForm(vent: soffit, geometry: demo.geometry)
        XCTAssertEqual(form.frame.surface, pose.surface)
        XCTAssertEqual(form.choices, VentDirectionChoice.choices(for: pose.surface))
        XCTAssertLessThan(degrees(between: form.frame.normal, measured), 0.5)
    }

    func testATiltedCeilingVentsDirectionControlIsBuiltOnItsPlate() throws {
        let measured = leaning(down, toward: SIMD3(1, 0, 0), degrees: 25)
        let tilted = try vent(at: SIMD3(0.5, ceilingY - 0.03, 0.5), normal: measured, tilt: 25, type: .supply)
        let form = VentDirectionForm(vent: tilted, geometry: demo.geometry)
        XCTAssertEqual(form.frame.surface, .ceiling)
        XCTAssertLessThan(degrees(between: form.frame.normal, measured), 0.5)
        XCTAssertFalse(form.isFromMeasurement)
    }
}
