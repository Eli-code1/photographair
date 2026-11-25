import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 33b: deciding and building the answers of the AR and 3D review screens, in the package.
final class HVACAnswerRecordingTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func makeRoom() async throws -> (InMemoryProjectStore, UUID, UUID, AnnotationEditor) {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "Lab", date: date))
        let room = try await store.createRoom(projectID: project.id, name: "Room")
        return (store, project.id, room.id, AnnotationEditor(store: store, projectID: project.id, roomID: room.id))
    }

    private func candidate(at center: SIMD3<Float>, status: HVACCandidateStatus = .stable, observations: Int = 6) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: observations, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8,
            firstSeen: 0, lastSeen: 3, status: status
        )
    }

    private func addVent(_ editor: AnnotationEditor, at position: SIMD3<Float>) async throws -> HVACAnnotation {
        try await editor.addManualHVAC(
            type: .returnAir, transform: try SpatialTransform.planeAligned(center: position, normal: SIMD3(0, -1, 0)),
            surfaceNormal: SIMD3(0, -1, 0), widthMeters: 0.5, heightMeters: 0.5, trackingQuality: .normal, now: date
        )
    }

    /// The 3D review knows the vent's id.
    func testAVentAddedByHandByIDIsRecordedWithTheNearestCandidate() async throws {
        let (store, projectID, roomID, editor) = try await makeRoom()
        let vent = try await addVent(editor, at: SIMD3(1, 2.9, 0))
        let hidden = candidate(at: SIMD3(1.2, 2.9, 0), status: .tracking, observations: 2)
        let outcome = await HVACAnswerRecording.recordAddedByHand(.id(vent.id), knownCandidates: [hidden], store: store, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(outcome, .recorded)
        let log = try await store.loadHVACAnswerLog()
        let entry = try XCTUnwrap(log.entries.first)
        XCTAssertEqual(entry.outcome, .addedByHand)
        XCTAssertEqual(entry.assignedType, .returnAir)
        XCTAssertEqual(entry.candidateID, hidden.id)
        XCTAssertEqual(entry.hiddenReason, .tooFewSightings)
    }

    /// Task 62: both ways of adding a vent by hand from a candidate hand over the answer they write,
    /// before it is written, so the candidate's picture is kept under that answer's id.
    func testTheHandAddedAnswersAreHandedOverToKeepThePicture() async throws {
        let (store, projectID, roomID, editor) = try await makeRoom()
        let handedOver = HandedOver()
        let vent = try await addVent(editor, at: SIMD3(1, 2.9, 0))
        let hidden = candidate(at: SIMD3(1.2, 2.9, 0), status: .tracking, observations: 2)
        let added = await HVACAnswerRecording.recordAddedByHand(
            .id(vent.id), knownCandidates: [hidden], store: store, projectID: projectID, roomID: roomID, date: date,
            keepingPicture: { await handedOver.add($0) }
        )
        let seen = candidate(at: SIMD3(0.5, 0.07, -1.4), status: .seenNotShown)
        let used = await HVACAnswerRecording.recordUsedSeenCandidate(
            seen, type: .supply, store: store, projectID: projectID, roomID: roomID, date: date,
            keepingPicture: { await handedOver.add($0) }
        )
        XCTAssertEqual(added, .recorded)
        XCTAssertEqual(used, .recorded)
        let log = try await store.loadHVACAnswerLog()
        let entries = await handedOver.entries
        XCTAssertEqual(entries, log.entries, "the same answers, ids and all")
        XCTAssertEqual(entries.map(\.candidateID), [hidden.id, seen.id])
        XCTAssertTrue(entries.allSatisfy(HVACAnsweredPictures.keepsPicture(for:)))
    }

    private actor HandedOver {
        var entries: [HVACAnswerEntry] = []
        func add(_ entry: HVACAnswerEntry) { entries.append(entry) }
    }

    /// AR knows the transform it saved.
    func testAVentAddedByHandByTransformIsFound() async throws {
        let (store, projectID, roomID, editor) = try await makeRoom()
        let vent = try await addVent(editor, at: SIMD3(-1, 2.9, 1))
        let outcome = await HVACAnswerRecording.recordAddedByHand(.transform(vent.transform), knownCandidates: [], store: store, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(outcome, .recorded)
        let entry = try await store.loadHVACAnswerLog().entries.first
        XCTAssertEqual(entry?.hiddenReason, .neverSeen)
    }

    func testAMissingVentIsNotRecorded() async throws {
        let (store, projectID, roomID, _) = try await makeRoom()
        let outcome = await HVACAnswerRecording.recordAddedByHand(.id(UUID()), knownCandidates: [], store: store, projectID: projectID, roomID: roomID, date: date)
        XCTAssertEqual(outcome, .ventNotFound)
        let count = try await store.loadHVACAnswerLog().entries.count
        XCTAssertEqual(count, 0)
    }

    /// A failed write is reported, never thrown: the user's save already succeeded.
    func testAFailedWriteIsReported() async throws {
        let outcome = await HVACAnswerRecording.record(
            HVACAnswerEntry(date: date, projectID: UUID(), roomID: UUID(), outcome: .rejected, assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling)),
            store: FailingAnswerStore()
        )
        XCTAssertEqual(outcome, .failed)
    }

    // MARK: Bring Back

    func testBringingBackARejectionIsAnAnswerAndTheRejectionCountsAsNone() throws {
        let projectID = UUID(), roomID = UUID(), candidateID = UUID()
        func floorAnswer(_ outcome: HVACAnswerOutcome, candidate: UUID = UUID(), at offset: TimeInterval) -> HVACAnswerEntry {
            HVACAnswerEntry(date: date.addingTimeInterval(offset), projectID: projectID, roomID: roomID, outcome: outcome,
                            assignedType: outcome == .confirmed ? .supply : nil, facts: HVACAnswerFacts(surfaceContext: .floor), candidateID: candidate)
        }
        let rejected = floorAnswer(.rejected, candidate: candidateID, at: 0)
        let takenBack = HVACAnswerEntryBuilder.rejectionTakenBack(rejected: rejected.facts, candidateID: candidateID, projectID: projectID, roomID: roomID, date: date.addingTimeInterval(1))
        XCTAssertEqual(takenBack.outcome, .rejectionTakenBack)
        let log = HVACAnswerLog(entries: [rejected, takenBack])
        XCTAssertEqual(log.effectiveEntries, [], "the rejection that was taken back counts as no answer")
        XCTAssertEqual(HVACAnswerModel(log: log).answerCount, 0)
        XCTAssertEqual(log.entries.count, 2, "the earlier rejection stays in the file")

        let later = HVACAnswerLog(entries: [rejected, takenBack, floorAnswer(.rejected, candidate: candidateID, at: 2)])
        XCTAssertEqual(later.effectiveEntries.map(\.outcome), [.rejected], "rejected again after being brought back counts")
    }
}

private actor FailingAnswerStore: HVACAnswerLogStoring {
    func loadHVACAnswerLog() async throws -> HVACAnswerLog { throw PersistenceError.corruptFile(file: HVACAnswerLog.fileName) }
    func appendHVACAnswer(_ entry: HVACAnswerEntry) async throws { throw PersistenceError.corruptFile(file: HVACAnswerLog.fileName) }
    func setHVACAnswersCountFrom(_ date: Date) async throws {}
    func takeOverHVACAnswers(_ entries: [HVACAnswerEntry], at date: Date) async throws -> Bool { false }
    func removeHVACAnswerRejectedDuringScan(candidateID: UUID) async throws -> Bool { throw PersistenceError.corruptFile(file: HVACAnswerLog.fileName) }
    func removeHVACAnswerConfirmed(candidateID: UUID) async throws -> HVACAnswerEntry? { throw PersistenceError.corruptFile(file: HVACAnswerLog.fileName) }
}
