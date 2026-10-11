import XCTest
@testable import IndoorAirMapperCore

/// Task 52: the look of a candidate's picture (MobileCLIP, `HVACPictureLookScore`) in the ranking,
/// in the files, in the answers, and in the details. The looks here are made up.
final class HVACVentLookTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.43)

    private func onWall(look: Double?) -> HVACCandidate {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.1, z: -1.49), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.5, heightMeters: 0.4, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.1, firstSeen: 0, lastSeen: 5, status: .stable
        )
        candidate.ventLook = look
        return candidate
    }

    // MARK: - The ranking

    func testTheLookGivesPointsForAndAgainstByDegree() {
        let scorer = HVACCandidateScorer()
        XCTAssertEqual(scorer.score(onWall(look: 0.96), context: room).components["looksLikeAVent"], 25)
        XCTAssertEqual(scorer.score(onWall(look: 0.45), context: room).components["looksLikeAVent"], 13)
        XCTAssertEqual(scorer.score(onWall(look: 0.02), context: room).components["looksLikeAVent"], -25)
        XCTAssertNil(scorer.score(onWall(look: nil), context: room).components["looksLikeAVent"], "no look, the ranking of before")
        let before = scorer.score(onWall(look: nil), context: room).total
        XCTAssertEqual(scorer.score(onWall(look: 0.02), context: room).total, max(0, before - 25))
    }

    /// The labels and colors of tasks 40 and 41 and the likeness stay; the look takes nothing away.
    func testTheLookRemovesNoOtherFact() {
        var picture = onWall(look: 0.01)
        picture.visionLabels = [HVACVisionLabel(identifier: "art", confidence: 0.9)]
        let components = HVACCandidateScorer().score(picture, context: room).components
        XCTAssertEqual(components["looksLikePicture"], -25)
        XCTAssertEqual(components["looksLikeAVent"], -25)
    }

    // MARK: - The file

    func testACandidateKeepsItsLookInTheFileAndOlderFilesHaveNone() throws {
        let roomID = UUID()
        var candidate = HVACCandidatesDocument.demo(roomID: roomID).candidates[0]
        candidate.ventLook = 0.83
        var info = HVACCandidateThumbnailInfo(candidateID: candidate.id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: 0.9)
        info.ventLook = 0.83
        let data = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: roomID, candidates: [candidate], thumbnails: [info]))
        let decoded = try HVACCandidatesDocument.decode(from: data)
        XCTAssertEqual(decoded.schemaVersion, 2)
        XCTAssertEqual(decoded.candidates.first?.ventLook, 0.83)
        XCTAssertEqual(decoded.thumbnails.first?.ventLook, 0.83)

        var older = candidate
        older.ventLook = nil
        let olderData = try JSONCoding.encoder().encode(HVACCandidatesDocument(schemaVersion: 1, roomID: roomID, candidates: [older]))
        XCTAssertFalse(String(data: olderData, encoding: .utf8)?.contains("ventLook") ?? true)
        let olderDecoded = try HVACCandidatesDocument.decode(from: olderData)
        XCTAssertEqual(olderDecoded.schemaVersion, 1, "an older file reads as it is")
        XCTAssertNil(olderDecoded.candidates.first?.ventLook)
    }

    func testTheLookOfThePictureReachesItsCandidate() {
        let candidate = onWall(look: nil)
        var info = HVACCandidateThumbnailInfo(candidateID: candidate.id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: 0.9)
        info.ventLook = 0.7
        XCTAssertEqual(HVACCandidate.addingThumbnailFacts(to: [candidate], from: [info]).first?.ventLook, 0.7)
        XCTAssertNil(HVACCandidate.addingThumbnailFacts(to: [candidate], from: []).first?.ventLook)
    }

    func testAFileOfANewerVersionIsRefused() {
        let json = #"{"schemaVersion": 3, "roomID": "B3D13A10-0000-4000-8000-000000000002", "candidates": []}"#
        XCTAssertThrowsError(try HVACCandidatesDocument.decode(from: Data(json.utf8))) { error in
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(found: 3, file: "hvac-candidates.json"))
        }
    }

    // MARK: - The answers

    func testAnAnswerKeepsTheLookOfItsCandidate() {
        let facts = HVACAnswerEntryBuilder.facts(of: onWall(look: 0.64), surface: .upperWall, context: room)
        XCTAssertEqual(facts.ventLook, 0.64)
    }

    func testTheAnswersFileOfBeforeReadsAndRisesToVersionTwoWithALook() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(rootDirectory: root)
        _ = try await store.listProjects()
        let url = root.appendingPathComponent(HVACAnswerLog.fileName)
        let before = HVACAnswerEntry(date: Date(timeIntervalSince1970: 0), projectID: UUID(), roomID: UUID(), outcome: .rejected,
                                     assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling))
        try JSONCoding.encoder().encode(HVACAnswerLog(schemaVersion: 1, entries: [before])).write(to: url)

        let read = try await store.loadHVACAnswerLog()
        XCTAssertEqual(read.schemaVersion, 1)
        XCTAssertNil(read.entries.first?.facts.ventLook)

        var answer = before
        answer.id = UUID()
        answer.facts.ventLook = 0.91
        try await store.appendHVACAnswer(answer)
        let after = try await store.loadHVACAnswerLog()
        XCTAssertEqual(after.schemaVersion, 2)
        XCTAssertEqual(after.entries.map(\.facts.ventLook), [nil, 0.91])

        try Data(#"{"schemaVersion": 3, "entries": []}"#.utf8).write(to: url)
        do {
            _ = try await store.loadHVACAnswerLog()
            XCTFail("a newer file must be refused")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .unsupportedSchemaVersion(found: 3, file: HVACAnswerLog.fileName))
        }
    }

    func testANewAnswersFileIsOfVersionTwo() {
        XCTAssertEqual(HVACAnswerLog().schemaVersion, 2)
        var log = HVACAnswerLog(schemaVersion: 1)
        log.append(HVACAnswerEntry(date: Date(timeIntervalSince1970: 0), projectID: UUID(), roomID: UUID(), outcome: .rejected,
                                   assignedType: nil, facts: HVACAnswerFacts(surfaceContext: .ceiling)))
        XCTAssertEqual(log.schemaVersion, 1, "an answer without a look leaves an older file as it is")
    }

    // MARK: - The details

    func testTheDetailsSayPlainlyWhetherThePictureLooksLikeAnAirVent() {
        func lines(_ look: Double?) -> [String] {
            let candidate = onWall(look: look)
            return HVACCandidateText.look(of: candidate, score: HVACCandidateScorer().score(candidate, context: room))
        }
        XCTAssertEqual(lines(0.96), ["Looks like an air vent."])
        XCTAssertEqual(lines(0.45), ["Looks like an air vent."])
        XCTAssertEqual(lines(0.3), [], "a few points either way say nothing")
        XCTAssertEqual(lines(0.15), ["Does not look like an air vent."])
        XCTAssertEqual(lines(0.0), ["Does not look like an air vent."])
        XCTAssertEqual(lines(nil), [])
    }

    func testTheTwoLinesAreInformationAmongTheVentCandidates() {
        XCTAssertEqual(AppMessage.ventLooksLikeAnAirVent.texts, ["Looks like an air vent."])
        XCTAssertEqual(AppMessage.ventDoesNotLookLikeAnAirVent.texts, ["Does not look like an air vent."])
        for message in [AppMessage.ventLooksLikeAnAirVent, .ventDoesNotLookLikeAnAirVent] {
            XCTAssertEqual(message.kind, .information)
            XCTAssertEqual(message.place, .ventCandidates)
        }
    }
}
