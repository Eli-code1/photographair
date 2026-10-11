import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 60, fix round 1: a tap on an early outline (a candidate the detector saw twice that the
/// tracker has not made stable yet) is the person saying "this is a vent". The candidate is stable
/// from the tap on, so it is kept and offered after the scan, in the list and in the marked-vents
/// sheet, whatever its sightings; the completion line and the sheet agree.
final class HVACMarkedEarlyCandidateTests: XCTestCase {
    private func box(at timestamp: TimeInterval, x: Float = 1) -> HVACWorldObservation {
        var observation = HVACWorldObservation(
            center: SIMD3(x, 2.7, -1), normal: SIMD3(0, -1, 0), widthMeters: 0.6, heightMeters: 0.6, planeFitErrorMeters: 0.005,
            visionConfidence: 0.8, grilleScore: 0.5, timestamp: timestamp, widthDirection: SIMD3(1, 0, 0)
        )
        observation.source = .detector
        observation.shape = .square
        return observation
    }

    private func earlyTracker() -> HVACCandidateTracker {
        var tracker = HVACCandidateTracker()
        tracker.ingest(box(at: 0))
        tracker.ingest(box(at: 1))
        return tracker
    }

    func testAMarkedEarlyCandidateIsStableFromTheTapOnAndKept() throws {
        var tracker = earlyTracker()
        let early = try XCTUnwrap(HVACLikelyCandidateRule.earlyDetectorCandidates(tracker.candidates).first)
        XCTAssertEqual(early.observationCount, 2)
        XCTAssertTrue(tracker.stableCandidates.isEmpty, "two sightings are not stable by themselves")

        XCTAssertTrue(tracker.markStable(candidateID: early.id))
        XCTAssertEqual(tracker.stableCandidates.map(\.id), [early.id])
        XCTAssertEqual(tracker.stableCandidates.first?.observationCount, 2, "its sightings are what they were")
        XCTAssertFalse(tracker.markStable(candidateID: UUID()), "an id the tracker does not know marks nothing")

        tracker.pruneStale(now: 10_000)
        XCTAssertEqual(tracker.stableCandidates.map(\.id), [early.id], "a marked one is not pruned as stale")
        tracker.ingest(box(at: 10_001))
        XCTAssertEqual(tracker.stableCandidates.first?.status, .stable, "and stays stable")
        XCTAssertEqual(tracker.candidates.count, 1)
    }

    func testAnUnmarkedEarlyCandidateIsNotOfferedAsBefore() {
        let tracker = earlyTracker()
        var numbering = HVACCandidateNumbering()
        let list = HVACCandidateListBuilder.build(
            candidates: tracker.stableCandidates, context: RoomSpatialContext(), annotations: RoomAnnotations(roomID: UUID()), numbering: &numbering
        )
        XCTAssertTrue((list.likely + list.lessLikely).isEmpty)
    }

    func testTheMarkedEarlyCandidateIsInTheListAndTheSheetAndTheCountsAgree() throws {
        var tracker = earlyTracker()
        tracker.ingest(box(at: 0, x: -1))
        for second in 1...5 { tracker.ingest(box(at: TimeInterval(second), x: -1)) }
        let early = try XCTUnwrap(HVACLikelyCandidateRule.earlyDetectorCandidates(tracker.candidates).first)
        let seenOften = try XCTUnwrap(tracker.stableCandidates.first)
        XCTAssertNotEqual(early.id, seenOften.id)
        let marked = [early.id, seenOften.id]
        for id in marked { tracker.markStable(candidateID: id) }

        var numbering = HVACCandidateNumbering()
        let list = HVACCandidateListBuilder.build(
            candidates: tracker.stableCandidates, context: RoomSpatialContext(), annotations: RoomAnnotations(roomID: UUID()), numbering: &numbering
        )
        XCTAssertTrue((list.likely + list.lessLikely).contains { $0.id == early.id }, "offered after the scan")
        // Task 66: the marks are stored and the list opens with the group "Marked during the scan".
        let marks = marked.map { HVACScanMark(candidateID: $0, markedAt: Date(timeIntervalSince1970: 0)) }
        let group = HVACScanMarks.group(list, marks: marks)
        XCTAssertEqual(Set(group.marked.map(\.id)), Set(marked))
        XCTAssertEqual(HVACScanMarks.groupTitle(count: group.marked.count), "Marked during the scan (2)")
    }
}
