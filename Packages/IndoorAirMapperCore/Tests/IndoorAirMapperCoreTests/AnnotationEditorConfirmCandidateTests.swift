import XCTest
@testable import IndoorAirMapperCore

/// Confirming a candidate is ONE save, so a failure can never leave half a confirm behind that a
/// retry would duplicate (review finding 2).
class AnnotationEditorConfirmCandidateTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private let candidate = HVACCandidate(
        center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
        widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.02,
        meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable
    )
    private let score = HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling)

    func testDischargePatternIsStoredInTheSameSave() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()

        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .supply, dischargePattern: .fourWay, now: Support.date)

        XCTAssertEqual(hvac.dischargePattern, .fourWay)
        let saves = await store.saveAnnotationsCalls
        XCTAssertEqual(saves, 1)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.hvac.map(\.dischargePattern), [.fourWay])
    }

    func testDefaultDischargePatternIsUnknown() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .returnAir, now: Support.date)
        XCTAssertEqual(hvac.dischargePattern, .unknown)
    }

    func testFailedSaveStoresNothingAndTheCandidateStaysListed() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        await store.setFailSaveAnnotations(true)

        do {
            _ = try await editor.confirmCandidate(candidate, score: score, type: .supply, dischargePattern: .fourWay, now: Support.date)
            XCTFail("the save should have failed")
        } catch {}

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertTrue(stored.hvac.isEmpty)
        let list = HVACCandidateListBuilder.build(candidates: [candidate], context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: stored)
        XCTAssertEqual(list.count, 1)
    }

    /// The annotation was saved but hvac-candidates.json still lists the candidate (its write
    /// failed). The next list must not offer it again, so no retry can duplicate it.
    func testSavedConfirmWithFailedCandidateFileWriteIsNotOfferedAgain() async throws {
        let store = FailingProjectStore(wrapping: makeStore())
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let staleFile = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: roomID, candidates: [candidate]))
        try await store.saveArtifact(staleFile, kind: .hvacCandidates, projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.confirmCandidate(candidate, score: score, type: .supply, now: Support.date)
        await store.setFailSaveArtifact(true)
        do {
            try await store.saveArtifact(Data(), kind: .hvacCandidates, projectID: projectID, roomID: roomID)
            XCTFail("the write should have failed")
        } catch {}

        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.hvac.count, 1)
        let fileCandidates = try HVACCandidatesDocument.decode(from: staleFile).candidates
        let list = HVACCandidateListBuilder.build(candidates: fileCandidates, context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: stored)
        XCTAssertTrue(list.isEmpty)
    }
}

/// Audit TEST-9: every test above once more on the disk store, which encodes every save and can refuse a value.
final class AnnotationEditorConfirmCandidateTestsOnDisk: AnnotationEditorConfirmCandidateTests {
    override var usesDiskStore: Bool { true }
}
