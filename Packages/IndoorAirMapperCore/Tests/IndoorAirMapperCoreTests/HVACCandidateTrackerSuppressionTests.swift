import XCTest
import simd
@testable import IndoorAirMapperCore

/// Resolved spots (rejected or confirmed) must not come back as new candidates (spec §33, §132, §166).
final class HVACCandidateTrackerSuppressionTests: XCTestCase {
    private func observation(center: SIMD3<Float>, timestamp: TimeInterval) -> HVACWorldObservation {
        HVACWorldObservation(
            center: center, normal: SIMD3(0, -1, 0), widthMeters: 0.6, heightMeters: 0.6,
            planeFitErrorMeters: 0.005, visionConfidence: 0.9, grilleScore: nil, timestamp: timestamp
        )
    }

    private let vent = SIMD3<Float>(1, 3, 1)

    func testConfirmedCandidateIsNotTrackedAgainAtTheSameSpot() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<4 { tracker.ingest(observation(center: vent, timestamp: TimeInterval(index))) }
        let confirmed = try XCTUnwrap(tracker.stableCandidates.first)
        tracker.remove(candidateID: confirmed.id)
        for index in 0..<10 { tracker.ingest(observation(center: vent + SIMD3(0.02, 0, 0), timestamp: TimeInterval(10 + index))) }
        XCTAssertTrue(tracker.candidates.isEmpty)
    }

    /// For example a candidate carried from the file after a restart, which this tracker never saw.
    func testSuppressingASpotWithNoTrackedCandidate() {
        var tracker = HVACCandidateTracker()
        tracker.suppress(center: vent)
        for index in 0..<10 { tracker.ingest(observation(center: vent, timestamp: TimeInterval(index))) }
        XCTAssertTrue(tracker.candidates.isEmpty)
    }

    func testTrackerSeededWithConfirmedHVACCenterIgnoresThatSpotButNotOneMeterAway() {
        var tracker = HVACCandidateTracker(rejected: [], suppressedCenters: [vent])
        for index in 0..<4 {
            tracker.ingest(observation(center: vent, timestamp: TimeInterval(index)))
            tracker.ingest(observation(center: vent + SIMD3(1, 0, 0), timestamp: TimeInterval(index)))
        }
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(tracker.candidates.first?.center.x ?? 0, 2, accuracy: 1e-4)
    }

    func testNonFiniteSuppressedCenterIsIgnored() {
        var tracker = HVACCandidateTracker()
        tracker.suppress(center: SIMD3(.nan, 3, 0))
        tracker.ingest(observation(center: vent, timestamp: 0))
        XCTAssertEqual(tracker.candidates.count, 1)
    }
}
