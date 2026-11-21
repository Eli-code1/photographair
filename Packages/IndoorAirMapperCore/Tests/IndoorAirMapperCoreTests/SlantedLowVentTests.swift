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

    /// At its corners: every one of its 14 sightings a four-corner fit, all reading the same facing (fix round 2: the
    /// tracker says so in `cornerAgreement`). On a center hit: detector boxes laid on their center hits, as an older file
    /// or a b111 candidate would be.
    private enum Measured { case atItsCorners, onACenterHit }

    private struct NotKept: Error {}

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, measured: Measured = .atItsCorners, width: Float = 0.25, height: Float = 0.10) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 14, positionSpreadMeters: 0.03,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 0, y: 0, z: 1)
        )
        switch measured {
        case .atItsCorners:
            made.cornerNormal = made.normal
            made.cornerSightings = made.observationCount
            made.cornerAgreement = 1
        case .onACenterHit:
            made.boxSource = .detectorPlane
            made.seenByDetector = 6
            made.centerHitSightings = 6
        }
        return made
    }

    private func place(of candidate: HVACCandidate, file: StaticString = #filePath, line: UInt = #line) throws -> HVACCandidatePlace {
        guard case .kept(let place) = try rules().verdict(for: candidate) else {
            XCTFail("kept", file: file, line: line)
            throw NotKept()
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

    // MARK: Fix round 1: the four-corner sightings' own facing, center hits ignored

    /// The controller's ruling: one center hit no longer throws away a vent's four-corner readings. A candidate keeps
    /// the mean facing of its four-corner sightings and their count; with at least 3 of them that facing decides the
    /// slant and the tilt.
    private func mixed(cornerFacing: SIMD3<Float>, cornerSightings: Int?, centerHitFacing: SIMD3<Float>, centerHits: Int, at center: SIMD3<Float>? = nil, agreement: Double = 1) -> HVACCandidate {
        let corners = max(cornerSightings ?? 12, 0)
        let mean = simd_normalize(Float(corners) * simd_normalize(cornerFacing) + Float(centerHits) * simd_normalize(centerHitFacing))
        var made = candidate(at: center ?? kickBoxCenter, normal: mean)
        made.observationCount = corners + centerHits
        made.seenByDetector = centerHits
        made.boxSource = .detectorPlane
        made.centerHitSightings = centerHits
        made.cornerNormal = cornerSightings.map { _ in CodableVector3(simd_normalize(cornerFacing)) }
        made.cornerSightings = cornerSightings
        made.cornerAgreement = cornerSightings.map { _ in agreement }
        return made
    }

    func testASlantedVentWithTwelveCornerSightingsAndThreeCenterHitsKeepsItsSlant() async throws {
        let measured = slanted(40)
        let vent = mixed(cornerFacing: measured, cornerSightings: 12, centerHitFacing: up, centerHits: 3)
        let place = try place(of: vent)
        guard case .wall = place.surface else { return XCTFail("on the wall's foot") }
        XCTAssertLessThan(degrees(between: place.normal.simd, measured), 0.01, "the four-corner facing, center hits ignored")
        let saved = try await saved(vent)
        XCTAssertEqual(saved.plateTiltDegrees, 40, "the tilt is the four-corner facing's lean from the wall")
        XCTAssertLessThan(degrees(between: try XCTUnwrap(saved.surfaceNormal?.simd), measured), 0.01)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: saved, geometry: try room()))
        XCTAssertEqual(pose.surface, .wall)
        XCTAssertEqual(pose.tiltDegrees, 40)
        XCTAssertLessThan(degrees(between: pose.plateNormal, measured), 0.5, "drawn as the tilt says")
    }

    func testWithOnlyTwoCornerSightingsItStaysFlat() async throws {
        let vent = mixed(cornerFacing: slanted(40), cornerSightings: 2, centerHitFacing: up, centerHits: 3)
        try assertFlatOnTheFloor(vent, "2 four-corner sightings are too few, and it has center hits")
        let saved = try await saved(vent)
        XCTAssertNil(saved.plateTiltDegrees)
    }

    func testAFlatFloorRegisterWhoseCornerSightingsReadStraightUpStaysFlat() async throws {
        let nearlyUp = simd_normalize(cos(8 * Float.pi / 180) * up + sin(8 * Float.pi / 180) * intoRoom)
        let register = mixed(cornerFacing: nearlyUp, cornerSightings: 40, centerHitFacing: slanted(30), centerHits: 3, at: SIMD3(-1.85, 0.03, -0.3))
        try assertFlatOnTheFloor(register, "its corners read 8 degrees from straight up")
        let saved = try await saved(register)
        XCTAssertNil(saved.plateTiltDegrees)
    }

    func testAnOlderMixedCandidateWithoutTheNewFieldsBehavesAsBefore() async throws {
        let older = mixed(cornerFacing: slanted(40), cornerSightings: nil, centerHitFacing: up, centerHits: 3)
        XCTAssertNil(older.cornerNormal)
        XCTAssertNil(older.cornerAgreement)
        try assertFlatOnTheFloor(older, "an older file: one center hit keeps it flat, as b111 ruled")
        let saved = try await saved(older)
        XCTAssertNil(saved.plateTiltDegrees)
    }

    /// The same facing gives b111's tilt to a wall vent higher up, so the drawn plate matches the tilt.
    func testAHighWallVentWithCenterHitsTakesItsTiltFromItsCornerSightings() async throws {
        let wallFacing = intoRoom
        let leaning = simd_normalize(cos(30 * Float.pi / 180) * wallFacing - sin(30 * Float.pi / 180) * up)
        let high = mixed(cornerFacing: leaning, cornerSightings: 12, centerHitFacing: wallFacing, centerHits: 3, at: SIMD3(wallX + 0.03, 2.2, 0.4))
        let saved = try await saved(high)
        XCTAssertEqual(saved.plateTiltDegrees, 30)
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: saved, geometry: try room()))
        XCTAssertLessThan(degrees(between: pose.plateNormal, leaning), 0.5)
    }

    // MARK: Fix round 1: the tracker keeps the four-corner sums

    private func sighting(normal: SIMD3<Float>, boxSource: HVACBoxSource?, source: HVACCandidateSource, at timestamp: TimeInterval) -> HVACWorldObservation {
        var made = HVACWorldObservation(
            center: kickBoxCenter, normal: simd_normalize(normal), widthMeters: 0.25, heightMeters: 0.10,
            planeFitErrorMeters: 0.002, visionConfidence: 0.9, timestamp: timestamp, widthDirection: SIMD3(0, 0, 1)
        )
        made.boxSource = boxSource
        made.source = source
        return made
    }

    func testTheTrackerKeepsTheFourCornerFacingAndTheFileWritesItOnlyWhenThereIsOne() throws {
        let corners = slanted(40)
        let centerHit = slanted(55)
        var tracker = HVACCandidateTracker()
        tracker.ingest(sighting(normal: corners, boxSource: nil, source: .rectangle, at: 0))
        tracker.ingest(sighting(normal: centerHit, boxSource: .detectorPlane, source: .detector, at: 1))
        tracker.ingest(sighting(normal: corners, boxSource: .rectangle, source: .detector, at: 2))
        tracker.ingest(sighting(normal: corners, boxSource: nil, source: .rectangle, at: 3))
        let mixedCandidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(mixedCandidate.observationCount, 4)
        XCTAssertEqual(mixedCandidate.cornerSightings, 3, "the rectangle search's own and the detector box that took a rectangle's corners")
        XCTAssertLessThan(degrees(between: try XCTUnwrap(mixedCandidate.cornerNormal?.simd), corners), 0.01)
        XCTAssertGreaterThan(degrees(between: mixedCandidate.normal.simd, corners), 1, "the candidate's own normal is the mean of every sighting, as before")
        XCTAssertEqual(try XCTUnwrap(mixedCandidate.cornerAgreement), 1, accuracy: 1e-5, "three views read the same facing")
        let decoded = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONCoding.encoder().encode(mixedCandidate))
        XCTAssertEqual(decoded, mixedCandidate)

        // Views that read another lean each agree less: 30 and 60 degrees up give the cosine of 15.
        var differing = HVACCandidateTracker()
        differing.ingest(sighting(normal: slanted(36), boxSource: nil, source: .rectangle, at: 0))
        differing.ingest(sighting(normal: slanted(54), boxSource: nil, source: .rectangle, at: 1))
        let apart = try XCTUnwrap(differing.candidates.first)
        XCTAssertEqual(apart.cornerSightings, 2)
        XCTAssertEqual(try XCTUnwrap(apart.cornerAgreement), Double(cos(9 * Float.pi / 180)), accuracy: 1e-4, "each 9 degrees from their mean")

        var centerOnly = HVACCandidateTracker()
        centerOnly.ingest(sighting(normal: centerHit, boxSource: .detectorPlane, source: .detector, at: 0))
        let hits = try XCTUnwrap(centerOnly.candidates.first)
        XCTAssertNil(hits.cornerNormal)
        XCTAssertNil(hits.cornerSightings)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(hits)) as? [String: Any])
        XCTAssertNil(object["cornerNormal"])
        XCTAssertNil(object["cornerSightings"])
        XCTAssertNil(object["cornerAgreement"])
    }

    // MARK: Fix round 2 (the review): the four-corner sightings must agree

    /// The review's case, from the Testtttt register of review C (57C004EE, numbers moved into the made-up room): a
    /// register lying on the floor against the wall, measured 0.32 by 0.07 m, 0.075 m above the floor, 0.012 m from
    /// the wall, reading half up. Its four-corner fits caught the wall, so every view read another lean: here from 10 to
    /// 60 degrees up, which agree to about 0.956, less than the cosine of 15 degrees (0.966).
    private func testttttRegister(metersFromTheWall: Float, agreement: Double) -> HVACCandidate {
        var register = candidate(at: SIMD3(wallX + metersFromTheWall, 0.075, -0.6), normal: SIMD3(0.866, 0.5, 0), width: 0.32, height: 0.07)
        register.observationCount = 21
        register.cornerSightings = 21
        register.cornerAgreement = agreement
        return register
    }

    private var agreementOfViewsFrom10To60DegreesUp: Double {
        let normals = stride(from: Float(10), through: 60, by: 10).map { slanted($0) }
        return Double(simd_length(normals.reduce(.zero, +)) / Float(normals.count))
    }

    func testTheReviewsFourCornerRegisterWhoseViewsDisagreeStaysFlat() async throws {
        let agreement = agreementOfViewsFrom10To60DegreesUp
        XCTAssertLessThan(agreement, Double(cos(15 * Float.pi / 180)))
        for meters: Float in [0.012, 0.022] {
            let register = testttttRegister(metersFromTheWall: meters, agreement: agreement)
            try assertFlatOnTheFloor(register, "\(meters) m from the wall, its views disagree")
            let vent = try await saved(register)
            XCTAssertNil(vent.plateTiltDegrees, "\(meters) m from the wall")
        }
    }

    /// The margin the review asked to see: with views that all read the same, the same plate is a slanted face once the
    /// wall is 1 cm further back (it no longer reaches behind the wall), and stays flat while it would.
    func testTheSameRegisterReadAlikeFromEveryViewIsASlantOnlyWhenItFitsInFrontOfTheWall() throws {
        try assertFlatOnTheFloor(testttttRegister(metersFromTheWall: 0.012, agreement: 1), "it would reach 5 mm behind the wall")
        guard case .wall = try place(of: testttttRegister(metersFromTheWall: 0.022, agreement: 1)).surface else {
            return XCTFail("1 cm further out, every view alike: a slanted face")
        }
    }

    func testFourCornerSightingsThatDisagreeGiveNoTiltOnAHighWallEither() async throws {
        let leaning = simd_normalize(cos(30 * Float.pi / 180) * intoRoom - sin(30 * Float.pi / 180) * up)
        var high = candidate(at: SIMD3(wallX + 0.03, 2.2, 0.4), normal: leaning)
        high.cornerAgreement = 0.9
        let vent = try await saved(high)
        XCTAssertNil(vent.plateTiltDegrees, "b111 trusted it before; its views disagree, so now it is flat")
    }

    /// Review finding 2: a candidate that never went through the room rules, its normal the mean of every sighting with
    /// center hits in it, gets no tilt from that mean.
    func testARawMixedCandidateNotThroughTheRulesGetsNoTilt() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try room(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let leaning = simd_normalize(cos(40 * Float.pi / 180) * intoRoom - sin(40 * Float.pi / 180) * up)
        let raw = mixed(cornerFacing: leaning, cornerSightings: 12, centerHitFacing: intoRoom, centerHits: 3, at: SIMD3(wallX + 0.03, 2.2, 0.4))
        XCTAssertGreaterThan(degrees(between: raw.normal.simd, leaning), 5, "the raw normal is the mixed mean")
        let vent = try await editor.confirmCandidate(raw, score: HVACCandidateScore(total: 85, level: .high, surfaceContext: .upperWall), type: .returnAir, now: Support.date)
        XCTAssertNil(vent.plateTiltDegrees)
    }

    /// Review finding 3: the list, rebuilt from its own kept candidates (Vent on another row, Bring Back), keeps every
    /// vent where it was. A four-corner facing within 35 degrees of its wall is kept; one past that keeps the mean of
    /// every sighting, as before; both stay listed.
    func testARebuiltListKeepsItsWallVents() throws {
        let geometry = try room()
        func leaningDown(_ degrees: Float) -> SIMD3<Float> {
            simd_normalize(cos(degrees * .pi / 180) * intoRoom - sin(degrees * .pi / 180) * up)
        }
        let within = mixed(cornerFacing: leaningDown(30), cornerSightings: 12, centerHitFacing: intoRoom, centerHits: 3, at: SIMD3(wallX + 0.03, 2.2, 0.4))
        let past = mixed(cornerFacing: leaningDown(40), cornerSightings: 4, centerHitFacing: leaningDown(5), centerHits: 12, at: SIMD3(wallX + 0.03, 2.2, -0.6))
        XCTAssertLessThan(degrees(between: past.normal.simd, intoRoom), 35, "its mixed mean is on the wall")
        func build(_ candidates: [HVACCandidate]) -> HVACCandidateList {
            HVACCandidateListBuilder.build(candidates: candidates, context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry, locale: Locale(identifier: "en_US"))
        }
        let first = build([within, past])
        let rows = first.likely + first.lessLikely
        XCTAssertEqual(Set(rows.map(\.id)), [within.id, past.id])
        let keptWithin = try XCTUnwrap(first.row(for: within.id)).candidate
        let keptPast = try XCTUnwrap(first.row(for: past.id)).candidate
        XCTAssertLessThan(degrees(between: keptWithin.normal.simd, leaningDown(30)), 0.05, "its four-corner facing")
        XCTAssertLessThan(degrees(between: keptPast.normal.simd, past.normal.simd), 0.05, "past 35 degrees: the mean of every sighting")
        let again = build(rows.map(\.candidate))
        XCTAssertEqual(Set((again.likely + again.lessLikely).map(\.id)), [within.id, past.id], "nothing set aside on the rebuild")
        XCTAssertEqual(again.row(for: within.id)?.candidate.normal, keptWithin.normal)
        XCTAssertEqual(again.row(for: past.id)?.candidate.normal, keptPast.normal)
    }

    /// Review minor 6: where two walls are near, a slanted face lies on the wall it leans out of, though the other is
    /// nearer. Here a low partition 0.30 m in front of the west wall (an alcove): the box stands 0.18 m out from the
    /// west wall, so 0.12 m from the partition, and its face leans out of the west wall toward the partition.
    func testItLiesOnTheWallItLeansOutOfThoughAnotherIsNearer() throws {
        var geometry = try room()
        let partition = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(wallX + 0.30, 1.25, 0), width: 3, height: 2.5, yaw: .pi / 2)
        geometry.surfaces.append(partition)
        let west = try westWall(geometry)
        let center = SIMD3<Float>(wallX + 0.18, 0.09, 0.4)
        let wall = try XCTUnwrap(SlantedWallFootVent.wall(center: center, normal: slanted(40), geometry: geometry))
        XCTAssertEqual(wall.surface.id, west.id, "the wall it leans out of, not the nearer one it faces")
        XCTAssertEqual(wall.normal.x, 1, accuracy: 1e-4)
        // Drawn there too, once saved with its tilt.
        var vent = try savedVent(normal: slanted(40), tilt: 40)
        vent.transform = try SpatialTransform.planeAligned(center: center, normal: slanted(40))
        let pose = try XCTUnwrap(VentSurfaceSnap.pose(for: vent, geometry: geometry))
        XCTAssertEqual(pose.surface, .wall)
        XCTAssertGreaterThanOrEqual(pose.transform.position.x, wallX - 1e-4)
        XCTAssertLessThan(pose.transform.position.x, wallX + 0.10, "on the west wall's foot, not the partition's")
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
