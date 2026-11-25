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
        for (meters, height) in [(Float(0.14), Float(0.08)), (0.19, 0.08), (0.12, 0.20)] {
            let low = measuredByDepth(candidate(at: SIMD3(wallX + meters, height, 0.4), normal: intoRoom))
            guard case .kept(let place) = try verdict(low) else { return XCTFail("kept, \(meters) m out") }
            XCTAssertEqual(place.surface, .wall(try westWall().id), "\(meters) m out, \(height) m up")
            XCTAssertEqual(simd_distance(place.normal.simd, intoRoom), 0, accuracy: 1e-4)
        }
        // Past task 65's 20 cm reach it is not at that wall.
        let far = measuredByDepth(candidate(at: SIMD3(wallX + 0.24, 0.08, 0.4), normal: intoRoom))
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
}
