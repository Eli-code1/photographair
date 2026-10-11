import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 58, point 3: what was dismissed with the X during the scan is listed after the scan in a
/// folded group, and "Bring Back" offers it again.
final class HVACDismissedDuringScanTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.7)

    private func vent(_ x: Float, id: UUID = UUID()) -> HVACCandidate {
        HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: 20, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    // MARK: - The group

    func testTheGroupIsThereOnlyWithADismissedOne() {
        let offered = vent(0), dismissed = vent(2)
        let without = HVACCandidateListBuilder.build(candidates: [offered], context: room, annotations: RoomAnnotations(roomID: UUID()))
        XCTAssertTrue(without.dismissed.isEmpty)
        XCTAssertFalse(without.hasDismissedGroup)

        let with = HVACCandidateListBuilder.build(
            candidates: [offered, dismissed], context: room, annotations: RoomAnnotations(roomID: UUID()), dismissedDuringScan: [dismissed]
        )
        XCTAssertTrue(with.hasDismissedGroup)
        XCTAssertEqual(with.dismissed.map(\.id), [dismissed.id])
        XCTAssertFalse((with.likely + with.lessLikely).contains { $0.id == dismissed.id }, "a dismissed one is not offered")
        XCTAssertEqual(with.count, 1, "nor counted")
        let row = with.dismissed[0]
        XCTAssertEqual(row.placeAndSizeText, "Ceiling, 0.6 by 0.6 m", "the same two lines")
        XCTAssertTrue(["Likely", "Possible", "Unlikely"].contains(row.secondLineText))
        XCTAssertGreaterThan(row.number, 0)
    }

    func testBringBackPutsItBackIntoTheListAndTheGroupShrinks() {
        let offered = vent(0), first = vent(2), second = vent(-2)
        var candidates = [offered]
        var dismissed = [first, second]
        HVACDismissedCandidates.bringBack(first.id, from: &dismissed, into: &candidates)
        XCTAssertEqual(dismissed.map(\.id), [second.id])
        XCTAssertEqual(candidates.map(\.id), [offered.id, first.id])
        let list = HVACCandidateListBuilder.build(candidates: candidates, context: room, annotations: RoomAnnotations(roomID: UUID()), dismissedDuringScan: dismissed)
        XCTAssertTrue((list.likely + list.lessLikely).contains { $0.id == first.id })
        XCTAssertEqual(list.dismissed.map(\.id), [second.id])

        HVACDismissedCandidates.bringBack(second.id, from: &dismissed, into: &candidates)
        HVACDismissedCandidates.bringBack(second.id, from: &dismissed, into: &candidates)
        XCTAssertEqual(candidates.filter { $0.id == second.id }.count, 1, "brought back once")
        XCTAssertFalse(HVACCandidateListBuilder.build(candidates: candidates, context: room, annotations: RoomAnnotations(roomID: UUID()), dismissedDuringScan: dismissed).hasDismissedGroup)
    }

    func testTheTexts() {
        XCTAssertEqual(HVACCandidateText.dismissedSection, "Dismissed during the scan")
        XCTAssertEqual(AppMessage.ventsDismissedDuringScan.kind, .information)
        XCTAssertEqual(AppMessage.ventsDismissedDuringScan.place, .ventCandidates)
        XCTAssertEqual(AppMessage.ventsDismissedDuringScan.texts, ["Dismissed during the scan", "Bring Back"])
    }

    // MARK: - The file

    func testTheFileKeepsTheDismissedOnesAndOlderFilesHaveNone() throws {
        let roomID = UUID()
        let dismissed = vent(2)
        let data = try JSONCoding.encoder().encode(HVACCandidatesDocument(roomID: roomID, candidates: [vent(0)], dismissedDuringScan: [dismissed]))
        XCTAssertEqual(try HVACCandidatesDocument.decode(from: data).dismissedDuringScan.map(\.id), [dismissed.id])
        let older = Data(#"{"schemaVersion": 2, "roomID": "\#(roomID.uuidString)", "candidates": []}"#.utf8)
        XCTAssertEqual(try HVACCandidatesDocument.decode(from: older).dismissedDuringScan, [])
    }

    // MARK: - The tracker

    func testLiftingTheSuppressionLetsTheSpotBeSeenAgain() {
        var tracker = HVACCandidateTracker(suppressedCenters: [SIMD3(5, 2.7, 0)])
        tracker.suppress(center: SIMD3(0, 2.7, 0))
        let here = HVACWorldObservation(center: SIMD3(0, 2.7, 0), normal: SIMD3(0, -1, 0), widthMeters: 0.6, heightMeters: 0.6, planeFitErrorMeters: 0.005, visionConfidence: 0.9, grilleScore: 0.6, timestamp: 0)
        tracker.ingest(here)
        XCTAssertTrue(tracker.candidates.isEmpty, "suppressed")
        XCTAssertEqual(tracker.liftSuppression(around: SIMD3(0.01, 2.7, 0)), 1)
        tracker.ingest(here)
        XCTAssertEqual(tracker.candidates.count, 1, "seen again")
        var there = here
        there.center = SIMD3(5, 2.7, 0)
        tracker.ingest(there)
        XCTAssertEqual(tracker.candidates.count, 1, "the other spot stays suppressed")
    }

    // MARK: - The answer

    private func entry(_ outcome: HVACAnswerOutcome, _ candidateID: UUID, duringScan: Bool) -> HVACAnswerEntry {
        var facts = HVACAnswerFacts(surfaceContext: .ceiling)
        facts.answeredDuringScan = duringScan
        return HVACAnswerEntry(date: Date(), projectID: UUID(), roomID: UUID(), outcome: outcome, assignedType: nil, facts: facts, candidateID: candidateID)
    }

    func testBringBackRemovesOnlyTheRejectionGivenDuringTheScan() {
        let id = UUID(), other = UUID()
        let inTheList = entry(.rejected, id, duringScan: false)
        let duringScan = entry(.rejected, id, duringScan: true)
        let otherOne = entry(.rejected, other, duringScan: true)
        var log = HVACAnswerLog(entries: [inTheList, duringScan, otherOne])
        XCTAssertTrue(log.removeRejectionAnsweredDuringScan(of: id))
        XCTAssertEqual(log.entries.map(\.id), [inTheList.id, otherOne.id])
        XCTAssertFalse(log.removeRejectionAnsweredDuringScan(of: id), "nothing left to remove")
    }

    func testTheStoresRemoveIt() async throws {
        let id = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("t58-bring-back-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let stores: [any HVACAnswerLogStoring] = [ProjectStore(rootDirectory: root), InMemoryProjectStore()]
        for store in stores {
            try await store.appendHVACAnswer(entry(.rejected, id, duringScan: true))
            let removed = try await store.removeHVACAnswerRejectedDuringScan(candidateID: id)
            XCTAssertTrue(removed)
            let left = try await store.loadHVACAnswerLog().entries
            XCTAssertTrue(left.isEmpty)
            let again = try await store.removeHVACAnswerRejectedDuringScan(candidateID: id)
            XCTAssertFalse(again)
        }
    }
}
