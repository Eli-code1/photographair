import XCTest
@testable import IndoorAirMapperCore

/// Task 66, point 2. The owner: "if something is overlayed and tapped as a vent during the initial
/// process it should be labeled as such in the later annotation." A tap is stored at once, the
/// list opens with the group "Marked during the scan (N)", and the vent saved from it says so.
final class HVACScanMarksTests: XCTestCase {
    private let roomID = UUID(uuidString: "00000000-0000-4000-8000-0000000000AA") ?? UUID()
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func document() -> HVACCandidatesDocument { .demo(roomID: roomID) }

    func testATapMarksWithTheTimeAndASecondTapTakesTheMarkBack() {
        let id = UUID()
        var marks = HVACScanMarks.toggled([], id, at: t0)
        XCTAssertEqual(marks, [HVACScanMark(candidateID: id, markedAt: t0)])
        let other = UUID()
        marks = HVACScanMarks.toggled(marks, other, at: t0.addingTimeInterval(5))
        XCTAssertEqual(marks.map(\.candidateID), [id, other], "in the order marked")
        marks = HVACScanMarks.toggled(marks, id, at: t0.addingTimeInterval(9))
        XCTAssertEqual(marks.map(\.candidateID), [other])
        XCTAssertEqual(HVACScanMarks.removing(other, from: marks), [])
    }

    func testTheMarksFileKeepsTheIdAndTheTimeAndRefusesANewerFile() throws {
        let id = UUID()
        let file = HVACScanMarksDocument(roomID: roomID, marks: [HVACScanMark(candidateID: id, markedAt: t0)])
        let data = try JSONCoding.encoder().encode(file)
        XCTAssertEqual(try HVACScanMarksDocument.decode(from: data), file)
        XCTAssertEqual(RoomArtifact.scanMarks.fileName, "hvac-scan-marks.json")
        var newer = file
        newer.schemaVersion = HVACScanMarksDocument.currentSchemaVersion + 1
        XCTAssertThrowsError(try HVACScanMarksDocument.decode(from: JSONCoding.encoder().encode(newer)))
        XCTAssertThrowsError(try HVACScanMarksDocument.decode(from: Data("not json".utf8)))
        // A file of another room marks nothing here.
        XCTAssertEqual(HVACScanMarksDocument(roomID: UUID(), marks: file.marks).marks(of: roomID), [])
        XCTAssertEqual(file.marks(of: roomID), file.marks)
    }

    func testTheStoreKeepsTheMarksInTheRoomsFiles() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date(timeIntervalSince1970: 0)))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let id = UUID()
        let marks = try await HVACScanMarkFiles.toggle(id, at: t0, store: store, projectID: project.id, roomID: room.id, readBack: nil)
        XCTAssertEqual(marks.map(\.candidateID), [id])
        let stored = await store.artifactData(.scanMarks, projectID: project.id, roomID: room.id)
        let data = try XCTUnwrap(stored)
        XCTAssertEqual(try HVACScanMarksDocument.decode(from: data).marks, marks)
        let again = try await HVACScanMarkFiles.toggle(id, at: t0, store: store, projectID: project.id, roomID: room.id, readBack: marks)
        XCTAssertEqual(again, [])
    }

    func testTheGroupListsTheMarkedRowsAtTheTopAndTheRestBelow() {
        let doc = document()
        let list = HVACCandidateListBuilder.build(candidates: doc.candidates, context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: RoomAnnotations(roomID: roomID))
        XCTAssertEqual(list.count, 3)
        let second = doc.candidates[2].id, first = doc.candidates[0].id
        let marks = [HVACScanMark(candidateID: second, markedAt: t0), HVACScanMark(candidateID: first, markedAt: t0.addingTimeInterval(1)), HVACScanMark(candidateID: UUID(), markedAt: t0)]
        let split = HVACScanMarks.group(list, marks: marks)
        XCTAssertEqual(split.marked.map(\.id), [second, first], "in the order marked; a mark without a row is left out")
        XCTAssertEqual((split.rest.likely + split.rest.lessLikely).map(\.id), [doc.candidates[1].id], "a marked row is not listed twice")
        XCTAssertEqual(split.rest.headline, list.headline, "the count still counts every possible vent")
        XCTAssertEqual(HVACScanMarks.groupTitle(count: split.marked.count), "Marked during the scan (2)")
        XCTAssertTrue(HVACScanMarks.group(list, marks: []).marked.isEmpty)
    }

    /// Audit VENT-15 (task 96): a tap during the scan is newer than any rejection it can meet, so the mark wins: the row
    /// is in the group without its "rejected before", and it is kept as it was (before, it was never kept).
    func testAMarkWinsOverARowRejectedBefore() {
        let doc = document()
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(rejecting: doc.candidates[0], scanCompletedAt: nil, at: t0)]
        let list = HVACCandidateListBuilder.build(candidates: doc.candidates, context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: annotations)
        XCTAssertNotNil((list.likely + list.lessLikely).first { $0.id == doc.candidates[0].id }?.rejectedBefore, "the old rejection matches")
        let marks = [HVACScanMark(candidateID: doc.candidates[0].id, markedAt: t0)]
        let split = HVACScanMarks.group(list, marks: marks)
        XCTAssertEqual(split.marked.map(\.id), [doc.candidates[0].id])
        XCTAssertNil(split.marked.first?.rejectedBefore)
        XCTAssertEqual(HVACScanMarks.keptAsTheyWere(list, marks: marks).map(\.row.id), [doc.candidates[0].id])
    }

    func testTheVentSavedFromTheGroupSaysItWasMarkedDuringTheScan() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date(timeIntervalSince1970: 0)))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let editor = AnnotationEditor(store: store, projectID: project.id, roomID: room.id)
        let candidate = HVACCandidatesDocument.demo(roomID: room.id).candidates[0]
        let score = HVACCandidateScorer().score(candidate, context: RoomSpatialContext(floorY: 0, ceilingY: 3))
        let marked = try await editor.confirmCandidate(candidate, score: score, type: .supply, airAnswer: .airComesOut, markedDuringScan: true, now: t0)
        XCTAssertEqual(marked.provenance.markedDuringScan, true)
        XCTAssertEqual(marked.airAnswer, .airComesOut)
        let other = try await editor.confirmCandidate(HVACCandidatesDocument.demo(roomID: room.id).candidates[1], score: score, type: .unknown, now: t0)
        XCTAssertNil(other.provenance.markedDuringScan)
        let plain = String(decoding: try JSONCoding.encoder().encode(other.provenance), as: UTF8.self)
        XCTAssertFalse(plain.contains("markedDuringScan"), "left out when not marked; older files read as before")
        let exported = String(decoding: try JSONCoding.encoder().encode(ExportHVAC(marked)), as: UTF8.self)
        XCTAssertTrue(exported.contains("markedDuringScan"))
        let readme = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: t0)
        XCTAssertTrue(readme.contains("markedDuringScan"))
    }

    func testTheGroupsTextsAreInTheMessageTable() {
        XCTAssertEqual(AppMessage.ventsMarkedDuringScan.kind, .information)
        XCTAssertEqual(AppMessage.ventsMarkedDuringScan.place, .ventCandidates)
        XCTAssertEqual(AppMessage.ventsMarkedDuringScan.texts, [HVACScanMarks.groupTitle(count: 2)])
    }
}
