import XCTest
import simd
@testable import IndoorAirMapperCore

/// What an answer entry holds, and what a vent added by hand says about the detection.
final class HVACAnswerEntryBuilderTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 3)
    private let projectID = UUID()
    private let roomID = UUID()
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func candidate(center: SIMD3<Float>, normal: SIMD3<Float> = SIMD3(0, -1, 0), observations: Int = 6, status: HVACCandidateStatus = .stable, side: Float = 0.6, grille: Double? = 0.8) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal), widthMeters: side, heightMeters: side,
            observationCount: observations, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille,
            firstSeen: 0, lastSeen: 3, status: status
        )
    }

    private func vent(at position: SIMD3<Float>) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: try SpatialTransform.planeAligned(center: position, normal: SIMD3(0, -1, 0)),
            widthMeters: 0.5, heightMeters: 0.5, surfaceNormal: CodableVector3(x: 0, y: -1, z: 0), detectionMethod: .manual,
            userConfirmed: true, createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    func testConfirmedEntryKeepsWhatWasKnown() {
        let seen = candidate(center: SIMD3(0, 2.98, 0))
        let score = HVACCandidateScorer().score(seen, context: room)
        let entry = HVACAnswerEntryBuilder.confirmed(seen, score: score, type: .returnAir, context: room, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(entry.outcome, .confirmed)
        XCTAssertEqual(entry.assignedType, .returnAir)
        XCTAssertEqual(entry.candidateID, seen.id)
        XCTAssertEqual(entry.facts.surfaceContext, .ceiling)
        XCTAssertEqual(entry.facts.heightAboveFloorMeters ?? 0, 2.98, accuracy: 1e-4)
        XCTAssertEqual(entry.facts.widthMeters ?? 0, 0.6, accuracy: 1e-4)
        XCTAssertEqual(entry.facts.grilleScore, 0.8)
        XCTAssertEqual(entry.facts.observationCount, 6)
        XCTAssertEqual(entry.facts.positionSpreadMeters ?? 0, 0.02, accuracy: 1e-4)
        XCTAssertEqual(entry.facts.planeFitErrorMeters ?? 0, 0.005, accuracy: 1e-4)
    }

    func testRejectedEntryHasNoType() {
        let seen = candidate(center: SIMD3(0, 2.98, 0))
        let entry = HVACAnswerEntryBuilder.rejected(seen, score: HVACCandidateScorer().score(seen, context: room), context: room, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(entry.outcome, .rejected)
        XCTAssertNil(entry.assignedType)
    }

    /// A vent added by hand 0.2 m from a candidate that was never shown takes its values and says why.
    func testHandAddedVentNearAHiddenCandidateTakesItsValuesAndNamesTheReason() throws {
        let hidden = candidate(center: SIMD3(1.2, 2.98, 0), observations: 2, status: .tracking)
        let far = candidate(center: SIMD3(-3, 2.98, 0))
        let entry = HVACAnswerEntryBuilder.addedByHand(
            try vent(at: SIMD3(1.0, 2.98, 0)), candidates: [far, hidden], annotations: RoomAnnotations(roomID: roomID),
            context: room, projectID: projectID, roomID: roomID, date: date
        )
        XCTAssertEqual(entry.outcome, .addedByHand)
        XCTAssertEqual(entry.assignedType, .supply)
        XCTAssertEqual(entry.candidateID, hidden.id)
        XCTAssertEqual(entry.hiddenReason, .tooFewSightings)
        XCTAssertEqual(entry.facts.observationCount, 2)
        XCTAssertEqual(entry.facts.surfaceContext, .ceiling)
    }

    func testHandAddedVentNearALowScoredCandidate() throws {
        let low = candidate(center: SIMD3(1, 1.0, 1), normal: SIMD3(0, 1, 0), grille: nil)
        let entry = HVACAnswerEntryBuilder.addedByHand(try vent(at: SIMD3(1, 1.1, 1)), candidates: [low], annotations: RoomAnnotations(roomID: roomID), context: room, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(entry.hiddenReason, .scoredLow)
    }

    func testHandAddedVentNearARejectedCandidate() throws {
        let rejectedOne = candidate(center: SIMD3(1, 2.98, 0))
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(rejecting: rejectedOne, scanCompletedAt: nil, at: date)]
        let entry = HVACAnswerEntryBuilder.addedByHand(try vent(at: SIMD3(1.1, 2.98, 0)), candidates: [rejectedOne], annotations: annotations, context: room, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(entry.hiddenReason, .rejectedBefore)
    }

    func testHandAddedVentTheDetectionNeverSaw() throws {
        let entry = HVACAnswerEntryBuilder.addedByHand(
            try vent(at: SIMD3(1, 2.98, 0)), candidates: [candidate(center: SIMD3(1.6, 2.98, 0))], annotations: RoomAnnotations(roomID: roomID),
            context: room, projectID: projectID, roomID: roomID, date: date
        )
        XCTAssertNil(entry.candidateID)
        XCTAssertEqual(entry.hiddenReason, .neverSeen)
        XCTAssertEqual(entry.facts.surfaceContext, .ceiling, "the vent's own place")
        XCTAssertEqual(entry.facts.widthMeters ?? 0, 0.5, accuracy: 1e-6)
        XCTAssertNil(entry.facts.observationCount)
    }

    /// Old files of candidates and annotations still read.
    func testOldRejectedCandidateWithoutTheNewFieldsDecodes() throws {
        let json = #"{"id":"B3D13A10-0000-4000-8000-000000000099","center":{"x":1,"y":2.9,"z":0},"widthMeters":0.6,"heightMeters":0.6,"rejectedAt":"2026-09-27T12:00:00Z"}"#
        let rejected = try JSONCoding.decoder().decode(RejectedHVACCandidate.self, from: Data(json.utf8))
        XCTAssertNil(rejected.normal)
        XCTAssertNil(rejected.candidate)
        XCTAssertNil(rejected.scanCompletedAt)
    }
}

// MARK: - Rejecting and bringing back

extension HVACAnswerEntryBuilderTests {
    func testARejectedCandidateCanBeBroughtBack() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Lab", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Room")
        let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
        let seen = candidate(center: SIMD3(1, 2.98, 0))
        try await editor.rejectCandidate(seen, now: date)
        var stored = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        let rejection = try XCTUnwrap(stored.rejectedHVACCandidates.first)
        XCTAssertEqual(rejection.candidate?.id, seen.id)
        XCTAssertEqual(rejection.normal, seen.normal)

        let restored = try await editor.restoreRejectedCandidate(id: rejection.id)
        XCTAssertEqual(restored?.id, seen.id)
        stored = try await store.loadAnnotations(projectID: project.id, roomID: room.id)
        XCTAssertTrue(stored.rejectedHVACCandidates.isEmpty)
        let list = HVACCandidateListBuilder.build(candidates: [seen], context: self.room, annotations: stored)
        XCTAssertEqual(list.likely.map(\.id), [seen.id], "offered again")
    }
}
