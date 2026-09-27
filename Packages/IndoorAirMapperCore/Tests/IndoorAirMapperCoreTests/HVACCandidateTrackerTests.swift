import XCTest
import simd
@testable import IndoorAirMapperCore

final class HVACCandidateTrackerTests: XCTestCase {
    private func observation(
        center: SIMD3<Float>,
        normal: SIMD3<Float> = SIMD3(0, -1, 0),
        width: Float = 0.6,
        height: Float = 0.6,
        timestamp: TimeInterval = 0
    ) -> HVACWorldObservation {
        HVACWorldObservation(
            center: center,
            normal: normal,
            widthMeters: width,
            heightMeters: height,
            planeFitErrorMeters: 0.005,
            visionConfidence: 0.9,
            grilleScore: nil,
            timestamp: timestamp
        )
    }

    /// Review Focus 3 (degenerate geometry): a non-finite observation must never crash the
    /// tracker or be silently averaged into a candidate's running mean.
    func testNonFiniteObservationIsIgnoredWithoutCrashing() {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(center: SIMD3(Float.nan, 3, 0), timestamp: 0))

        XCTAssertTrue(tracker.candidates.isEmpty)
    }

    /// spec §33: three observations of the same vent, close but not identical.
    func testCloseObservationsMergeIntoOneCandidate() {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(center: SIMD3(2.13, 2.71, -1.20), timestamp: 0))
        tracker.ingest(observation(center: SIMD3(2.15, 2.70, -1.18), timestamp: 1))
        tracker.ingest(observation(center: SIMD3(2.14, 2.72, -1.21), timestamp: 2))

        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(tracker.candidates.first?.observationCount, 3)
    }

    /// spec §103: observations far enough apart are different vents.
    func testFarObservationsGiveTwoCandidates() {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(center: SIMD3(0, 3, 0), timestamp: 0))
        tracker.ingest(observation(center: SIMD3(1.0, 3, 0), timestamp: 1))

        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testNormalsNinetyDegreesApartGiveTwoCandidates() {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(center: SIMD3(0, 3, 0), normal: SIMD3(0, -1, 0), timestamp: 0))
        tracker.ingest(observation(center: SIMD3(0, 3, 0), normal: SIMD3(1, 0, 0), timestamp: 1))

        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testVeryDifferentSizesGiveTwoCandidates() {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(center: SIMD3(0, 3, 0), width: 0.6, height: 0.6, timestamp: 0))
        tracker.ingest(observation(center: SIMD3(0, 3, 0), width: 0.1, height: 0.1, timestamp: 1))

        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testStatusIsTrackingAtThreeAndStableAtFour() {
        var tracker = HVACCandidateTracker()
        let center = SIMD3<Float>(0, 3, 0)
        for i in 0..<3 {
            tracker.ingest(observation(center: center, timestamp: TimeInterval(i)))
        }
        XCTAssertEqual(tracker.candidates.first?.status, .tracking)

        tracker.ingest(observation(center: center, timestamp: 3))
        XCTAssertEqual(tracker.candidates.first?.status, .stable)
    }

    func testRejectedCandidateSuppressesFurtherObservationsAtThatSpot() {
        var tracker = HVACCandidateTracker()
        let center = SIMD3<Float>(0, 3, 0)
        tracker.ingest(observation(center: center, timestamp: 0))
        guard let candidateID = tracker.candidates.first?.id else {
            return XCTFail("expected a candidate before rejecting it")
        }
        XCTAssertNotNil(tracker.reject(candidateID: candidateID, at: Date(timeIntervalSince1970: 0)))
        XCTAssertTrue(tracker.candidates.isEmpty)

        for i in 1...10 {
            tracker.ingest(observation(center: center, timestamp: TimeInterval(i)))
        }
        XCTAssertTrue(tracker.candidates.isEmpty)
    }

    func testRejectedCandidatesPassedToInitAlsoSuppress() {
        let rejectedCenter = CodableVector3(SIMD3<Float>(0, 3, 0))
        let rejected = RejectedHVACCandidate(
            center: rejectedCenter,
            widthMeters: 0.6,
            heightMeters: 0.6,
            rejectedAt: Date(timeIntervalSince1970: 0)
        )
        var tracker = HVACCandidateTracker(rejected: [rejected])
        tracker.ingest(observation(center: rejectedCenter.simd, timestamp: 0))

        XCTAssertTrue(tracker.candidates.isEmpty)
    }

    func testPruneStaleRemovesOldTrackingCandidateButKeepsStableOne() {
        var tracker = HVACCandidateTracker()
        let staleCenter = SIMD3<Float>(0, 3, 0)
        let stableCenter = SIMD3<Float>(5, 3, 0)

        tracker.ingest(observation(center: staleCenter, timestamp: 0))
        for i in 0..<4 {
            tracker.ingest(observation(center: stableCenter, timestamp: TimeInterval(i)))
        }
        XCTAssertEqual(tracker.candidates.count, 2)
        XCTAssertEqual(tracker.stableCandidates.count, 1)

        tracker.pruneStale(now: HVACDetectionConstants.staleCandidateSeconds)

        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(tracker.candidates.first?.status, .stable)
    }

    func testRunningMeanOfCentersMatchesArithmeticMean() throws {
        var tracker = HVACCandidateTracker()
        let centers: [SIMD3<Float>] = [
            SIMD3(2.13, 2.71, -1.20),
            SIMD3(2.15, 2.70, -1.18),
            SIMD3(2.14, 2.72, -1.21),
        ]
        for (index, center) in centers.enumerated() {
            tracker.ingest(observation(center: center, timestamp: TimeInterval(index)))
        }

        let expectedMean = centers.reduce(SIMD3<Float>.zero, +) / Float(centers.count)
        let actualMean = try XCTUnwrap(tracker.candidates.first).center.simd

        XCTAssertEqual(simd_distance(actualMean, expectedMean), 0, accuracy: 0.005)
    }
}
