import XCTest
@testable import IndoorAirMapperCore

/// Task 62: every answered candidate keeps its picture in the room folder under
/// answered-pictures/<answerID>.jpg, with a sidecar of the answer, so each answer is a labeled
/// real crop. The owner's raw pictures: never in the export.
final class HVACAnsweredPicturesTests: ExportServiceTestCase {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])

    private func entry(_ outcome: HVACAnswerOutcome, candidateID: UUID? = UUID()) -> HVACAnswerEntry {
        var facts = HVACAnswerFacts(surfaceContext: .ceiling, widthMeters: 0.6, heightMeters: 0.3, grilleScore: 0.7)
        facts.ventLook = 0.82
        facts.detectorConfidence = 0.66
        facts.shape = .slot
        facts.source = .detector
        facts.seenByDetector = 3
        facts.answeredDuringScan = outcome == .rejected
        return HVACAnswerEntry(
            date: Date(timeIntervalSince1970: 1_790_000_000), projectID: UUID(), roomID: UUID(), outcome: outcome,
            assignedType: outcome == .rejected ? nil : .supply, facts: facts, candidateID: candidateID
        )
    }

    private var roomDirectory: URL { root.appendingPathComponent("room", isDirectory: true) }

    func testTheSidecarRoundTrip() throws {
        XCTAssertEqual(HVACAnsweredPictures.folderName, "answered-pictures")
        let answer = entry(.confirmed)
        XCTAssertEqual(HVACAnsweredPictures.keep(answer, jpeg: jpeg, roomDirectory: roomDirectory), .kept)

        let folder = roomDirectory.appendingPathComponent("answered-pictures", isDirectory: true)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(answer.id.uuidString + ".jpg")), jpeg, "the stored picture, byte for byte")
        let data = try Data(contentsOf: folder.appendingPathComponent(answer.id.uuidString + ".json"))
        let read = try JSONCoding.decoder().decode(HVACAnsweredPictureSidecar.self, from: data)
        XCTAssertEqual(read, HVACAnsweredPictureSidecar(entry: answer))
        XCTAssertEqual(read.answerID, answer.id)
        XCTAssertEqual(read.candidateID, answer.candidateID)
        XCTAssertEqual(read.outcome, .confirmed)
        XCTAssertEqual(read.assignedType, .supply)
        XCTAssertEqual(read.roomID, answer.roomID)
        XCTAssertEqual(read.date, answer.date)
        XCTAssertEqual(read.facts, answer.facts)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
        XCTAssertEqual(object["outcome"] as? String, "confirmed")
        XCTAssertEqual(object["assignedType"] as? String, "supply")
        let facts = try XCTUnwrap(object["facts"] as? [String: Any])
        XCTAssertEqual(facts["surfaceContext"] as? String, "ceiling")
        XCTAssertEqual(facts["widthMeters"] as? Double, 0.6)
        XCTAssertEqual(facts["grilleScore"] as? Double, 0.7)
        XCTAssertEqual(facts["ventLook"] as? Double, 0.82)
        XCTAssertEqual(facts["detectorConfidence"] as? Double, 0.66)
        XCTAssertEqual(facts["shape"] as? String, "slot")
        XCTAssertEqual(facts["source"] as? String, "detector")

        // A rejection has no type: the key is left out.
        let rejected = entry(.rejected)
        XCTAssertEqual(HVACAnsweredPictures.keep(rejected, jpeg: jpeg, roomDirectory: roomDirectory), .kept)
        let rejectedData = try Data(contentsOf: folder.appendingPathComponent(rejected.id.uuidString + ".json"))
        let rejectedObject = try XCTUnwrap(JSONSerialization.jsonObject(with: rejectedData) as? [String: Any])
        XCTAssertNil(rejectedObject["assignedType"])
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACAnsweredPictureSidecar.self, from: rejectedData), HVACAnsweredPictureSidecar(entry: rejected))
    }

    func testEveryOutcomeKeepsAPictureWhenOneExists() throws {
        for outcome in [HVACAnswerOutcome.confirmed, .rejected, .addedByHand] {
            let answer = entry(outcome)
            XCTAssertTrue(HVACAnsweredPictures.keepsPicture(for: answer), "\(outcome)")
            XCTAssertEqual(HVACAnsweredPictures.keep(answer, jpeg: jpeg, roomDirectory: roomDirectory), .kept, "\(outcome)")
            XCTAssertEqual(HVACAnsweredPictures.keep(entry(outcome), jpeg: nil, roomDirectory: roomDirectory), .noPicture, "\(outcome) without a picture")
            XCTAssertEqual(HVACAnsweredPictures.keep(entry(outcome), jpeg: Data(), roomDirectory: roomDirectory), .noPicture, "\(outcome), an empty file")
        }
        XCTAssertEqual(HVACAnsweredPictures.keptCount(inRoomDirectory: roomDirectory), 3, "one per answer that had a picture")

        // A vent added by hand where the app saw nothing has no candidate, so no picture.
        let neverSeen = entry(.addedByHand, candidateID: nil)
        XCTAssertFalse(HVACAnsweredPictures.keepsPicture(for: neverSeen))
        XCTAssertEqual(HVACAnsweredPictures.keep(neverSeen, jpeg: jpeg, roomDirectory: roomDirectory), .noCandidate)
        // Taking back a rejection is not an answer about the picture.
        let takenBack = entry(.rejectionTakenBack)
        XCTAssertFalse(HVACAnsweredPictures.keepsPicture(for: takenBack))
        XCTAssertEqual(HVACAnsweredPictures.keep(takenBack, jpeg: jpeg, roomDirectory: roomDirectory), .notKeptForThisOutcome)
        // A store without files (the in-memory store of UI tests).
        XCTAssertEqual(HVACAnsweredPictures.keep(entry(.confirmed), jpeg: jpeg, roomDirectory: nil), .noFolder)
        XCTAssertEqual(HVACAnsweredPictures.keptCount(inRoomDirectory: roomDirectory), 3)

        // A picture without its sidecar is not counted.
        try Data([0xFF]).write(to: roomDirectory.appendingPathComponent("answered-pictures/\(UUID().uuidString).jpg"))
        XCTAssertEqual(HVACAnsweredPictures.keptCount(inRoomDirectory: roomDirectory), 3)
    }

    func testOldRoomsWithoutTheFolderReadAsBefore() {
        XCTAssertNil(HVACAnsweredPictures.keptCount(inRoomDirectory: roomDirectory), "no folder, no line")
    }

    func testReopenedRejectionsReadTheirOwnCropAndSupportOlderPictures() throws {
        let candidates = HVACCandidatesDocument.demo(roomID: UUID()).candidates
        let first = try XCTUnwrap(candidates.first)
        let second = try XCTUnwrap(candidates.dropFirst().first)
        let legacyAnswer = entry(.rejected, candidateID: first.id)
        let rotatedAnswer = entry(.rejected, candidateID: second.id)
        let legacyRejection = RejectedHVACCandidate(rejecting: first, scanCompletedAt: nil, at: legacyAnswer.date)
        let rotatedRejection = RejectedHVACCandidate(rejecting: second, scanCompletedAt: nil, at: rotatedAnswer.date)
        let olderRejection = RejectedHVACCandidate(rejecting: second, scanCompletedAt: nil, at: rotatedAnswer.date.addingTimeInterval(-60))
        XCTAssertEqual(HVACAnsweredPictures.keep(legacyAnswer, jpeg: jpeg, roomDirectory: roomDirectory), .kept)
        XCTAssertEqual(HVACAnsweredPictures.keep(rotatedAnswer, jpeg: jpeg, roomDirectory: roomDirectory, orientation: .leftEdgeUp), .kept)

        let pictures = HVACAnsweredPictures.rejectedPictures(matching: [legacyRejection, rotatedRejection, olderRejection], inRoomDirectory: roomDirectory)

        XCTAssertEqual(pictures[legacyRejection.id]?.data, jpeg)
        XCTAssertEqual(pictures[legacyRejection.id]?.orientation, .up)
        XCTAssertEqual(pictures[rotatedRejection.id]?.data, jpeg)
        XCTAssertEqual(pictures[rotatedRejection.id]?.orientation, .leftEdgeUp)
        XCTAssertNil(pictures[olderRejection.id], "a new rejection cannot replace an older one's picture")
    }

    /// Point 2: the room screen's line under the dataset pictures line, when the folder exists.
    func testTheRoomScreenLine() {
        XCTAssertEqual(HVACAnsweredPictures.keptLine(count: 5), "5 answered vent pictures kept.")
        XCTAssertEqual(HVACAnsweredPictures.keptLine(count: 1), "1 answered vent picture kept.")
        XCTAssertEqual(HVACAnsweredPictures.keptLine(count: 0), "0 answered vent pictures kept.")
        XCTAssertEqual(AppMessage.roomAnsweredPictures.kind, .information)
        XCTAssertEqual(AppMessage.roomAnsweredPictures.place, .roomScreen)
        XCTAssertEqual(AppMessage.roomAnsweredPictures.texts, [HVACAnsweredPictures.keptLine(count: 12)])
    }

    /// Fix round 1: a pair is kept for an answer that exists, and removed when the answer is taken
    /// back (task 58's Bring Back removes the rejection given with the X from hvac-answers.json).
    func testBringBackRemovesThePairOfTheAnswerItTakesBack() async throws {
        let store = makeStore()
        let (project, room) = try await makeProjectAndRoom(store)
        let roomFolder = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(roomFolder)
        let candidateID = UUID()
        var dismissed = entry(.rejected, candidateID: candidateID)
        dismissed.projectID = project.id
        dismissed.roomID = room.id
        dismissed.facts.answeredDuringScan = true
        var confirmed = entry(.confirmed)
        confirmed.projectID = project.id
        confirmed.roomID = room.id
        try await store.appendHVACAnswer(dismissed)
        try await store.appendHVACAnswer(confirmed)
        XCTAssertEqual(HVACAnsweredPictures.keep(dismissed, jpeg: jpeg, roomDirectory: directory), .kept)
        XCTAssertEqual(HVACAnsweredPictures.keep(confirmed, jpeg: jpeg, roomDirectory: directory), .kept)
        XCTAssertEqual(HVACAnsweredPictures.keptCount(inRoomDirectory: directory), 2, "kept while the answers exist")

        let outcome = await HVACAnswerRecording.removeRejectionDuringScan(of: candidateID, projectStore: store)

        XCTAssertEqual(outcome, .recorded)
        let log = try await store.loadHVACAnswerLog()
        XCTAssertEqual(log.entries.map(\.id), [confirmed.id])
        let folder = HVACAnsweredPictures.folder(inRoomDirectory: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(dismissed.id.uuidString + ".jpg").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(dismissed.id.uuidString + ".json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(confirmed.id.uuidString + ".jpg").path))
        XCTAssertEqual(HVACAnsweredPictures.keptCount(inRoomDirectory: directory), 1, "the other answer keeps its pair")

        // The rule on its own: nothing to remove a second time, nor without a folder.
        XCTAssertFalse(HVACAnsweredPictures.remove(answerID: dismissed.id, roomDirectory: directory))
        XCTAssertFalse(HVACAnsweredPictures.remove(answerID: confirmed.id, roomDirectory: nil))
        XCTAssertEqual(
            HVACAnsweredPictures.removedLine(entry: dismissed),
            "answered picture removed answer=\(dismissed.id.uuidString) candidate=\(candidateID.uuidString) outcome=rejected"
        )
    }

    func testTheFlightRecorderLine() {
        let answer = entry(.confirmed)
        let candidate = answer.candidateID!.uuidString
        XCTAssertEqual(
            HVACAnsweredPictures.recordLine(.kept, entry: answer),
            "answered picture kept answer=\(answer.id.uuidString) candidate=\(candidate) outcome=confirmed"
        )
        XCTAssertEqual(
            HVACAnsweredPictures.recordLine(.noPicture, entry: answer),
            "answered picture none to keep (noPicture) answer=\(answer.id.uuidString) candidate=\(candidate) outcome=confirmed"
        )
        let neverSeen = entry(.addedByHand, candidateID: nil)
        XCTAssertEqual(
            HVACAnsweredPictures.recordLine(.noCandidate, entry: neverSeen),
            "answered picture none to keep (noCandidate) answer=\(neverSeen.id.uuidString) candidate=none outcome=addedByHand"
        )
    }

    func testTheExportLeavesTheAnsweredPicturesOut() async throws {
        let store = makeStore()
        let (project, room) = try await makeSyntheticProject(store)
        let folder = await store.roomDirectoryURL(projectID: project.id, roomID: room.id)
        let directory = try XCTUnwrap(folder)
        let answer = entry(.confirmed)
        XCTAssertEqual(HVACAnsweredPictures.keep(answer, jpeg: jpeg, roomDirectory: directory), .kept)

        let result = try await makeService(store).exportProject(id: project.id)

        XCTAssertTrue(result.report.passed, "\(result.report.checks.filter { !$0.passed })")
        let paths = try reader(result).entries.map(\.path)
        XCTAssertFalse(paths.contains { $0.contains("answered-pictures") || $0.contains(answer.id.uuidString) }, "\(paths)")
    }
}
