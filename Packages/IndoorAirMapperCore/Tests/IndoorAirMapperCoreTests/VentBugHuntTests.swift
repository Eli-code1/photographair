import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// The vent bug hunt of build 96 (bughunt-vents.md), one section per bug. A made-up room 4 by 3 by 2.5 m (walls at
/// x = -2 and 2, z = -1.5 and 1.5, the floor at y = 0); the owner's rooms never enter the repository.
final class VentBugHuntTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport
    private let intoRoom = SIMD3<Float>(1, 0, 0)
    private let up = SIMD3<Float>(0, 1, 0)
    private let wallX: Float = -2
    private var geometry: RoomGeometry?

    private func room() throws -> RoomGeometry {
        if let geometry { return geometry }
        let made = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date)
        geometry = made
        return made
    }

    private func westWall() throws -> RoomSurface {
        try XCTUnwrap(try room().surfaces.first { $0.kind == .wall && abs($0.transform.position.x - wallX) < 0.01 })
    }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.30, height: Float = 0.12) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 8, positionSpreadMeters: 0.03,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 0, y: 0, z: 1)
        )
    }

    /// Seen only as vent model boxes, each laid on its center hit: its facing is not trusted.
    private func onCenterHits(_ made: HVACCandidate) -> HVACCandidate {
        var made = made
        made.source = .detector
        made.seenByDetector = made.observationCount
        made.boxSource = .detectorPlane
        made.centerHitSightings = made.observationCount
        return made
    }

    /// Its facing measured by the depth inside its boxes (task 87), every view alike.
    private func measuredByDepth(_ made: HVACCandidate) -> HVACCandidate {
        var made = onCenterHits(made)
        made.cornerNormal = made.normal
        made.cornerSightings = made.observationCount
        made.cornerAgreement = 1
        made.depthPlaneSightings = made.observationCount
        return made
    }

    private func verdict(_ candidate: HVACCandidate) throws -> HVACCandidateRoomVerdict {
        try XCTUnwrap(HVACCandidateRoomRules(geometry: try room())).verdict(for: candidate)
    }

    // MARK: 1. A low wall vent near the floor: a measured facing decides, a center hit keeps task 65's rule

    /// A return low in the wall, 8 cm up and 14 cm out from the wall (the face of a baseboard register stands out),
    /// its level facing measured by depth: on the foot of that wall, facing the room. Before, a wall more than 10 cm
    /// away was not found, so it was laid flat on the floor.
    func testALevelFacingMeasuredNearTheFloorPutsTheVentOnTheWallFoot() throws {
        for (meters, height) in [(Float(0.14), Float(0.08)), (0.12, 0.20)] {
            let low = measuredByDepth(candidate(at: SIMD3(wallX + meters, height, 0.4), normal: intoRoom))
            guard case .kept(let place) = try verdict(low) else { return XCTFail("kept, \(meters) m out") }
            XCTAssertEqual(place.surface, .wall(try westWall().id), "\(meters) m out, \(height) m up")
            XCTAssertEqual(simd_distance(place.normal.simd, intoRoom), 0, accuracy: 1e-4)
        }
        // Review 2, L1: past the 15 cm a saved vent can be laid on its wall (`VentSurfaceSnap`), it is not at that wall,
        // so it is never saved floating in front of it.
        let far = measuredByDepth(candidate(at: SIMD3(wallX + 0.19, 0.08, 0.4), normal: intoRoom))
        if case .kept(let place) = try verdict(far) { XCTAssertEqual(place.surface, .floor, "beyond the reach, as before") }
    }

    /// The controller's ruling: a real floor register must not move to the wall, and a center hit cannot tell one
    /// from a low wall vent (review C's register read 9.4 cm up from its center hit), so center hits keep task 65's
    /// rule: on the floor, as before.
    func testACenterHitNearTheFloorKeepsTaskSixtyFivesRule() throws {
        let level = onCenterHits(candidate(at: SIMD3(wallX + 0.14, 0.08, 0.4), normal: intoRoom))
        guard case .kept(let place) = try verdict(level) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .floor, "a center hit 14 cm out, as before")
        let up = onCenterHits(candidate(at: SIMD3(wallX + 0.05, 0.094, 0.4), normal: SIMD3(0.737, 0.674, 0.05)))
        guard case .kept(let register) = try verdict(up) else { return XCTFail("kept") }
        XCTAssertEqual(register.surface, .floor, "review C's floor register stays on the floor")
    }

    // MARK: 2. Every vent model box gets its own picture

    private func sighting(_ center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.30, height: Float = 0.12, source: HVACCandidateSource = .rectangle, time: TimeInterval = 0) -> HVACWorldObservation {
        var made = HVACWorldObservation(center: center, normal: simd_normalize(normal), widthMeters: width, heightMeters: height, planeFitErrorMeters: 0.001, visionConfidence: source == .detector ? 0.6 : 1, timestamp: time, widthDirection: SIMD3(0, 0, 1))
        made.source = source
        if source == .detector { made.boxSource = .detectorPlane }
        return made
    }

    func testTheTrackerSaysWhichCandidateItJoinedASightingTo() throws {
        var tracker = HVACCandidateTracker()
        let first = try XCTUnwrap(tracker.ingest(sighting(SIMD3(0, 2.5, 0), normal: -up)))
        XCTAssertEqual(tracker.ingest(sighting(SIMD3(0.02, 2.5, 0), normal: -up, time: 1)), first, "the same vent")
        // A grille on the wall 15 cm from it, facing another way: its own candidate, not the nearest one.
        let other = try XCTUnwrap(tracker.ingest(sighting(SIMD3(-0.13, 2.4, 0), normal: intoRoom, time: 2)))
        XCTAssertNotEqual(other, first)
        XCTAssertEqual(Set(tracker.candidates.map(\.id)), [first, other])
        // Dropped: near a spot that was dealt with, or not finite.
        tracker.suppress(center: SIMD3(1, 1, 1))
        XCTAssertNil(tracker.ingest(sighting(SIMD3(1, 1, 1), normal: intoRoom)))
        XCTAssertNil(tracker.ingest(sighting(SIMD3(.nan, 1, 1), normal: intoRoom)))
    }

    func testAPictureIsKeptForTheCandidateItWasTakenOf() throws {
        var cache = HVACCandidateCropCache<String>()
        let vent = UUID(), poster = UUID()
        cache.storeBest("vent", quality: 0.6, for: vent)
        cache.storeBest("poster", quality: 1, for: poster)
        XCTAssertEqual(cache.crop(for: vent), "vent", "a rectangle's higher confidence elsewhere does not take its place")
        cache.storeBest("vent, worse", quality: 0.5, for: vent)
        XCTAssertEqual(cache.crop(for: vent), "vent")
        cache.storeBest("vent, better", quality: 0.7, for: vent)
        XCTAssertEqual(cache.crop(for: vent), "vent, better")
        cache.store("training crop", for: poster)
        XCTAssertEqual(cache.crop(for: poster), "training crop")
        cache.storeBest("not finite", quality: .nan, for: vent)
        XCTAssertEqual(cache.crop(for: vent), "vent, better")
    }

    /// A frame with 5 rectangles of the rectangle search (confidence 1) and one box of the vent model (0.6): the box
    /// gets one of the 4 pictures of the frame, first.
    func testTheVentModelsBoxesArePicturedFirst() {
        func box(_ confidence: Float, _ source: HVACCandidateSource) -> HVACImageCandidate {
            var made = HVACImageCandidate(topLeft: CGPoint(x: 0.1, y: 0.1), topRight: CGPoint(x: 0.2, y: 0.1), bottomRight: CGPoint(x: 0.2, y: 0.2), bottomLeft: CGPoint(x: 0.1, y: 0.2), visionConfidence: confidence)
            made.source = source
            return made
        }
        let frame = [box(1, .rectangle), box(0.9, .rectangle), box(1, .rectangle), box(0.95, .rectangle), box(0.6, .detector), box(1, .rectangle), box(0.7, .detector)]
        XCTAssertEqual(HVACThumbnailGeometry.encodeOrder(of: frame), [6, 4, 0, 2])
        XCTAssertEqual(HVACThumbnailGeometry.encodeOrder(of: Array(frame.prefix(2))), [0, 1])
    }

    // MARK: 3. A spot that was dealt with keeps away only the same thing

    func testASightingOfTheSameThingAsADealtWithSpotIsDropped() throws {
        let rejected = HVACResolvedSpot(center: SIMD3(wallX, 1.0, 0.4), normal: intoRoom, widthMeters: 0.30, heightMeters: 0.12)
        var tracker = HVACCandidateTracker()
        tracker.suppress(rejected)
        XCTAssertNil(tracker.ingest(sighting(SIMD3(wallX + 0.01, 1.03, 0.45), normal: intoRoom)), "the same grille seen again")
        // Something below it facing up, and a diffuser a quarter the size of a dismissed ceiling tile, are other things.
        XCTAssertNotNil(tracker.ingest(sighting(SIMD3(wallX + 0.15, 0.80, 0.4), normal: up)), "a thing below it, facing up")
        let tile = HVACResolvedSpot(center: SIMD3(0.5, 2.5, 0.5), normal: -up, widthMeters: 0.60, heightMeters: 0.60)
        tracker.suppress(tile)
        XCTAssertNotNil(tracker.ingest(sighting(SIMD3(0.5, 2.5, 0.5), normal: -up, width: 0.15, height: 0.15, time: 2)), "a diffuser a quarter of the tile")
        XCTAssertNil(tracker.ingest(sighting(SIMD3(0.52, 2.5, 0.5), normal: -up, width: 0.58, height: 0.6, time: 3)), "the tile again")
        // A spot known only by its place (an older record) keeps everything within 35 cm away, as before.
        tracker.suppress(center: SIMD3(1.5, 2.5, 1.0))
        XCTAssertNil(tracker.ingest(sighting(SIMD3(1.5, 2.5, 1.2), normal: -up, width: 0.15, height: 0.15, time: 4)))
    }

    func testARejectedCandidateAndASavedVentKeepTheirFacingAndSize() throws {
        var tracker = HVACCandidateTracker()
        let grille = try XCTUnwrap(tracker.ingest(sighting(SIMD3(wallX, 1.0, 0.4), normal: intoRoom)))
        XCTAssertNotNil(tracker.reject(candidateID: grille, at: Support.date))
        XCTAssertNotNil(tracker.ingest(sighting(SIMD3(wallX + 0.12, 0.8, 0.4), normal: up, time: 1)), "a floor register below a rejected grille")
        XCTAssertNil(tracker.ingest(sighting(SIMD3(wallX, 1.02, 0.42), normal: intoRoom, time: 2)), "the rejected grille")

        let vent = HVACAnnotation(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(0, 2.5, 0), normal: -up), widthMeters: 0.6, heightMeters: 0.6,
            surfaceNormal: CodableVector3(-up), detectionMethod: .visionAutomatic, userConfirmed: true, createdAt: Support.date, updatedAt: Support.date,
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true)
        )
        var saved = HVACCandidateTracker(rejected: [], suppressedSpots: [HVACResolvedSpot(vent: vent)])
        XCTAssertNil(saved.ingest(sighting(SIMD3(0.03, 2.5, 0), normal: -up, width: 0.6, height: 0.6)), "the saved diffuser")
        XCTAssertNotNil(saved.ingest(sighting(SIMD3(0.1, 2.3, -0.2), normal: SIMD3(0, 0, 1), width: 0.3, height: 0.15)), "a grille on a beam beside it")

        // The list's join and its "near a saved vent" use the same test.
        let besideIt = candidate(at: SIMD3(0.1, 2.3, -0.2), normal: SIMD3(0, 0, 1), width: 0.3, height: 0.15)
        let again = candidate(at: SIMD3(0.05, 2.5, 0), normal: -up, width: 0.55, height: 0.6)
        let split = HVACConfirmedVentJoin.split([besideIt, again], spots: [HVACResolvedSpot(vent: vent)])
        XCTAssertEqual(split.kept.map(\.id), [besideIt.id])
        XCTAssertEqual(split.joined.map(\.id), [again.id])
        let annotations = RoomAnnotations(roomID: UUID(), hvac: [vent])
        XCTAssertFalse(HVACRoomMemory.isNearSavedVent(besideIt, in: annotations))
        XCTAssertTrue(HVACRoomMemory.isNearSavedVent(again, in: annotations))
    }

    // MARK: 7. A saved vent says which search found it

    private func saved(_ candidate: HVACCandidate, geometry: RoomGeometry? = nil) async throws -> (HVACAnnotation, AnnotationEditor) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try geometry ?? room(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let vent = try await editor.confirmCandidate(candidate, score: HVACCandidateScore(total: 80, level: .high, surfaceContext: .ceiling), type: .supply, now: Support.date)
        return (vent, editor)
    }

    func testASavedVentSaysWhichSearchFoundItAndFromWhichCandidate() async throws {
        let box = onCenterHits(candidate(at: SIMD3(0.3, 2.5, 0.2), normal: -up, width: 0.3, height: 0.3))
        let (vent, _) = try await saved(box)
        XCTAssertEqual(vent.provenance.detectedBy, VentDetectionRecord(source: .detector, boxSource: .detectorPlane, candidateID: box.id))
        XCTAssertEqual(vent.provenance.detectionMethod, .visionRectangle, "the old field stays, for older readers")

        let rectangle = candidate(at: SIMD3(-0.3, 2.5, 0.2), normal: -up, width: 0.3, height: 0.3)
        let (other, _) = try await saved(rectangle)
        XCTAssertEqual(other.provenance.detectedBy, VentDetectionRecord(source: .rectangle, boxSource: nil, candidateID: rectangle.id))

        let json = try XCTUnwrap(String(data: try JSONCoding.encoder().encode(vent.provenance), encoding: .utf8))
        XCTAssertTrue(json.contains("\"detectedBy\""), json)
        let older = try JSONCoding.decoder().decode(AnnotationProvenance.self, from: Data(#"{"placementMethod":"visionProjection","classificationMethod":"userConfirmed","detectionMethod":"visionRectangle","estimated":true,"trackingQualityAtPlacement":"unknown"}"#.utf8))
        XCTAssertNil(older.detectedBy, "a file written before has none")
    }

    // MARK: 4. Deleting a vent the scan found takes back its answer and frees its spot

    func testDeletingAVentTheScanFoundTakesBackItsConfirmedAnswer() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try room(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let box = onCenterHits(candidate(at: SIMD3(0.3, 2.5, 0.2), normal: -up, width: 0.3, height: 0.3))
        let other = onCenterHits(candidate(at: SIMD3(-1.0, 2.5, 0.2), normal: -up, width: 0.3, height: 0.3))
        let score = HVACCandidateScore(total: 80, level: .high, surfaceContext: .ceiling)
        var vents: [HVACAnnotation] = []
        for made in [box, other] {
            vents.append(try await editor.confirmCandidate(made, score: score, type: .supply, now: Support.date))
            let entry = HVACAnswerEntryBuilder.confirmed(made, score: score, type: .supply, context: try room().spatialContext, projectID: projectID, roomID: roomID, date: Support.date)
            let recorded = await HVACAnswerRecording.record(entry, projectStore: store)
            XCTAssertEqual(recorded, .recorded)
        }
        try await editor.deleteHVAC(id: vents[0].id)
        let takenBack = await HVACAnswerRecording.takeBackConfirmation(of: vents[0], projectStore: store)
        XCTAssertEqual(takenBack, .recorded)
        let log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.map(\.candidateID), [other.id], "only the vent that is still saved stays confirmed")
        XCTAssertEqual(HVACAnswerModel(log: log).answerCount, 1)

        // A vent placed by hand has no confirmed answer to take back.
        var byHand = vents[1]
        byHand.detectionMethod = .manual
        byHand.provenance.detectedBy = nil
        let nothing = await HVACAnswerRecording.takeBackConfirmation(of: byHand, projectStore: store)
        XCTAssertEqual(nothing, .ventNotFound)
        let after = try await store.loadHVACAnswerLog()
        XCTAssertEqual(after.entries.count, 1)
    }

    /// The candidates the list joined with a vent (`joinedWithConfirmedVent`, kept in hvac-candidates.json) come back
    /// once that vent is gone, so a real vent beside a wrongly saved one is offered again.
    func testTheCandidatesJoinedWithADeletedVentComeBack() throws {
        let vent = HVACAnnotation(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(0, 2.5, 0), normal: -up), widthMeters: 0.6, heightMeters: 0.6,
            surfaceNormal: CodableVector3(-up), detectionMethod: .visionAutomatic, userConfirmed: true, createdAt: Support.date, updatedAt: Support.date,
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true)
        )
        var joined = candidate(at: SIMD3(0.05, 2.5, 0), normal: -up, width: 0.6, height: 0.6)
        joined.setAsideReason = .joinedWithConfirmedVent
        joined.status = .seenNotShown
        var tooSmall = candidate(at: SIMD3(1, 2.5, 0), normal: -up, width: 0.05, height: 0.05)
        tooSmall.setAsideReason = .tooSmall
        tooSmall.status = .seenNotShown

        let kept = HVACConfirmedVentJoin.releasing([joined, tooSmall], vents: [vent])
        XCTAssertEqual(kept.released, [])
        XCTAssertEqual(kept.stillUnshown.map(\.id), [joined.id, tooSmall.id])

        let gone = HVACConfirmedVentJoin.releasing([joined, tooSmall], vents: [])
        XCTAssertEqual(gone.released.map(\.id), [joined.id])
        XCTAssertNil(gone.released.first?.setAsideReason)
        XCTAssertEqual(gone.released.first?.status, .stable)
        XCTAssertEqual(gone.stillUnshown.map(\.id), [tooSmall.id])
    }

    func testTwoSpotsAreTheSameThingByTheSameTest() {
        let diffuser = HVACResolvedSpot(center: SIMD3(0, 2.5, 0), normal: -up, widthMeters: 0.6, heightMeters: 0.6)
        XCTAssertTrue(diffuser.isSameThing(as: HVACResolvedSpot(center: SIMD3(0.04, 2.5, 0), normal: -up, widthMeters: 0.55, heightMeters: 0.6)))
        XCTAssertFalse(diffuser.isSameThing(as: HVACResolvedSpot(center: SIMD3(0.04, 2.4, 0), normal: SIMD3(0, 0, 1), widthMeters: 0.3, heightMeters: 0.2)))
        XCTAssertTrue(diffuser.isSameThing(as: HVACResolvedSpot(center: SIMD3(0.2, 2.5, 0))), "a spot known only by its place")
    }

    // MARK: 5. A vent model box on a floor or ceiling seen at a slant keeps its size front to back

    private func camera(at eye: SIMD3<Float>, lookingAt target: SIMD3<Float>) -> CapturedCamera {
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
        let up = simd_cross(right, forward)
        let toWorld = simd_float4x4(columns: (SIMD4(right, 0), SIMD4(up, 0), SIMD4(-forward, 0), SIMD4(eye, 1)))
        let intrinsics = simd_float3x3(columns: (SIMD3(1593, 0, 0), SIMD3(0, 1593, 0), SIMD3(955, 720, 1)))
        return CapturedCamera(cameraToWorld: toWorld, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
    }

    private func box(around corners: [SIMD3<Float>], seenBy camera: CapturedCamera) throws -> HVACImageCandidate {
        let points = try corners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        let minX = CGFloat(points.map(\.x).min()!), maxX = CGFloat(points.map(\.x).max()!)
        let minY = CGFloat(points.map(\.y).min()!), maxY = CGFloat(points.map(\.y).max()!)
        var made = HVACImageCandidate(topLeft: CGPoint(x: minX, y: minY), topRight: CGPoint(x: maxX, y: minY), bottomRight: CGPoint(x: maxX, y: maxY), bottomLeft: CGPoint(x: minX, y: maxY), visionConfidence: 0.8)
        made.source = .detector
        made.boxSource = .detectorPlane
        return made
    }

    func testAFloorRegisterAndACeilingDiffuserSeenAtASlantKeepTheirSize() throws {
        // A floor register 0.30 m across and 0.20 m front to back, 1.6 m in front of the iPad held at 1.4 m.
        let register = SIMD3<Float>(0, 0, -1.6)
        let corners = [register + SIMD3(-0.15, 0, -0.10), register + SIMD3(0.15, 0, -0.10), register + SIMD3(0.15, 0, 0.10), register + SIMD3(-0.15, 0, 0.10)]
        let standing = camera(at: SIMD3(0, 1.4, 0), lookingAt: register)
        let onFloor = try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: try box(around: corners, seenBy: standing), centerHit: register, surfaceNormal: up, camera: standing, timestamp: 0))
        let sides = [onFloor.widthMeters, onFloor.heightMeters].sorted()
        XCTAssertEqual(sides[0], 0.20, accuracy: 0.02, "front to back, not foreshortened")
        XCTAssertEqual(sides[1], 0.30, accuracy: 0.02)

        // A ceiling slot 0.60 by 0.12 m, 2 m ahead, seen from below.
        let slot = SIMD3<Float>(0, 2.5, -2)
        let slotCorners = [slot + SIMD3(-0.30, 0, -0.06), slot + SIMD3(0.30, 0, -0.06), slot + SIMD3(0.30, 0, 0.06), slot + SIMD3(-0.30, 0, 0.06)]
        let below = camera(at: SIMD3(0, 1.4, 0), lookingAt: slot)
        let onCeiling = try XCTUnwrap(HVACDetectorBoxPlacement.observation(ofBox: try box(around: slotCorners, seenBy: below), centerHit: slot, surfaceNormal: -up, camera: below, timestamp: 0))
        let slotSides = [onCeiling.widthMeters, onCeiling.heightMeters].sorted()
        XCTAssertEqual(slotSides[0], 0.12, accuracy: 0.015, "not under the 12 cm minimum")
        XCTAssertEqual(slotSides[1], 0.60, accuracy: 0.03)

        // Seen almost along the floor (the iPad 5 cm up, 3 m away): refused, as a missing hit is.
        let grazing = camera(at: SIMD3(0, 0.05, 1.4), lookingAt: register)
        XCTAssertNil(HVACDetectorBoxPlacement.observation(ofBox: try box(around: corners, seenBy: grazing), centerHit: register, surfaceNormal: up, camera: grazing, timestamp: 0))
    }

    // MARK: 8. hvac-candidates.json lists each picture once

    func testEachCandidatesPictureIsListedOnce() {
        func info(_ id: UUID, _ confidence: Float) -> HVACCandidateThumbnailInfo {
            HVACCandidateThumbnailInfo(candidateID: id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: confidence)
        }
        let a = UUID(), b = UUID(), c = UUID()
        let listed = HVACCandidateThumbnailInfo.eachOnce([info(a, 0.9), info(b, 0.8), info(a, 0.5), info(c, 0.7), info(b, 0.1)])
        XCTAssertEqual(listed.map(\.candidateID), [a, b, c])
        XCTAssertEqual(listed.map(\.visionConfidence), [0.9, 0.8, 0.7], "the first of each is kept")
    }

    // MARK: 10. An answer given in the chooser during the scan says so

    func testAConfirmationAnsweredDuringTheScanSaysSo() {
        let box = onCenterHits(candidate(at: SIMD3(0.3, 2.5, 0.2), normal: -up))
        let score = HVACCandidateScore(total: 80, level: .high, surfaceContext: .ceiling)
        let later = HVACAnswerEntryBuilder.confirmed(box, score: score, type: .supply, context: RoomSpatialContext(), projectID: UUID(), roomID: UUID(), date: Support.date)
        XCTAssertFalse(later.facts.answeredDuringScan, "answered in the list after the scan, as before")
        let during = HVACAnswerEntryBuilder.confirmed(box, score: score, type: .supply, context: RoomSpatialContext(), projectID: UUID(), roomID: UUID(), date: Support.date, duringScan: true)
        XCTAssertTrue(during.facts.answeredDuringScan)
    }

    // MARK: 6. A vent is saved where Review in 3D draws it

    func testAFloorVentIsSavedOnTheFloorWhereItIsDrawn() async throws {
        // A center hit 7.6 cm up near a wall: a floor register by task 65's rule, saved on the floor, not above it.
        let register = onCenterHits(candidate(at: SIMD3(wallX + 0.09, 0.076, -0.3), normal: SIMD3(0.5, 0.8, 0), width: 0.26, height: 0.20))
        let kept = try XCTUnwrap(HVACCandidateSelection.select([register], geometry: try room()).kept.first)
        let (vent, _) = try await saved(kept)
        XCTAssertNil(vent.plateTiltDegrees)
        XCTAssertEqual(vent.transform.position.y, 0, accuracy: 1e-4, "on the floor")
        let drawn = VentSurfaceSnap.drawnTransform(for: vent, geometry: try room())
        XCTAssertLessThan(simd_distance(drawn.position, vent.transform.position), 1e-4, "where Review in 3D draws it")

        // A wall grille measured 3 cm out from its wall is saved on the wall.
        let grille = candidate(at: SIMD3(wallX + 0.03, 1.2, 0.5), normal: intoRoom)
        let (onWall, _) = try await saved(try XCTUnwrap(HVACCandidateSelection.select([grille], geometry: try room()).kept.first))
        XCTAssertEqual(onWall.transform.position.x, wallX, accuracy: 1e-4)
        XCTAssertLessThan(simd_distance(VentSurfaceSnap.drawnTransform(for: onWall, geometry: try room()).position, onWall.transform.position), 1e-4)
    }

    // MARK: 9. A candidate already saved is not saved twice

    func testTheRoomKnowsWhichCandidateAVentWasSavedFrom() async throws {
        let box = onCenterHits(candidate(at: SIMD3(0.3, 2.5, 0.2), normal: -up, width: 0.3, height: 0.3))
        let (vent, editor) = try await saved(box)
        let annotations = await editor.current
        XCTAssertEqual(annotations.ventSaved(fromCandidate: box.id)?.id, vent.id)
        XCTAssertNil(annotations.ventSaved(fromCandidate: UUID()))
    }
}
