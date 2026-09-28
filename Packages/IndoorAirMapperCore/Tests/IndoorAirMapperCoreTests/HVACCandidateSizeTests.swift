import XCTest
import simd
@testable import IndoorAirMapperCore

/// Which observations give a candidate its size. An observation without a direction does not say
/// which of its two sides lies along the width of the vent, so its sizes count only while the
/// candidate has no direction at all.
final class HVACCandidateSizeTests: XCTestCase {
    private let down = SIMD3<Float>(0, -1, 0)
    /// A direction in the plane of the ceiling.
    private let alongWidth = simd_normalize(SIMD3<Float>(0.8, 0, 0.6))

    private func observation(width: Float, height: Float, direction: SIMD3<Float>?, at time: TimeInterval) -> HVACWorldObservation {
        HVACWorldObservation(
            center: SIMD3(1, 3, 1), normal: down, widthMeters: width, heightMeters: height,
            planeFitErrorMeters: 0.005, visionConfidence: 0.9, grilleScore: nil, timestamp: time,
            widthDirection: direction
        )
    }

    func testFirstSightingWithoutADirectionGivesWayToTheSightingsWithOne() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(width: 0.6, height: 0.4, direction: nil, at: 0))
        for index in 1...5 {
            tracker.ingest(observation(width: 0.4, height: 0.6, direction: alongWidth, at: Double(index)))
        }

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(candidate.observationCount, 6, "the first sighting still counts as a sighting")
        XCTAssertEqual(candidate.widthMeters, 0.4, accuracy: 1e-4)
        XCTAssertEqual(candidate.heightMeters, 0.6, accuracy: 1e-4)
        let direction = try XCTUnwrap(candidate.widthDirection?.simd)
        XCTAssertEqual(abs(simd_dot(direction, alongWidth)), 1, accuracy: 1e-3)
    }

    func testLongVentFirstSeenWithoutADirectionIsStillOneCandidate() throws {
        // 0.9 x 0.3 m against 0.3 x 0.9 m is beyond the size limit as the sides are named. The
        // first sighting does not say how it is turned, so it is compared both ways.
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(width: 0.9, height: 0.3, direction: nil, at: 0))
        for index in 1...5 {
            tracker.ingest(observation(width: 0.3, height: 0.9, direction: alongWidth, at: Double(index)))
        }

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(candidate.widthMeters, 0.3, accuracy: 1e-4)
        XCTAssertEqual(candidate.heightMeters, 0.9, accuracy: 1e-4)
    }

    func testSightingWithoutADirectionDoesNotChangeTheSizeOfACandidateThatHasOne() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<3 {
            tracker.ingest(observation(width: 0.6, height: 0.4, direction: alongWidth, at: Double(index)))
        }
        // The same vent, its sides named the other way around, and no direction to say so.
        tracker.ingest(observation(width: 0.4, height: 0.6, direction: nil, at: 3))
        tracker.ingest(observation(width: 0.6, height: 0.4, direction: alongWidth, at: 4))

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(candidate.observationCount, 5)
        XCTAssertEqual(candidate.widthMeters, 0.6, accuracy: 1e-4)
        XCTAssertEqual(candidate.heightMeters, 0.4, accuracy: 1e-4)
    }

    func testCandidateThatNeverGetsADirectionAveragesTheSizesAsTheyCome() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<6 {
            let turned = !index.isMultiple(of: 2)
            tracker.ingest(observation(width: turned ? 0.4 : 0.6, height: turned ? 0.6 : 0.4, direction: nil, at: Double(index)))
        }

        XCTAssertEqual(tracker.candidates.count, 1)
        let candidate = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(candidate.observationCount, 6)
        XCTAssertEqual(candidate.widthMeters, 0.5, accuracy: 1e-4)
        XCTAssertEqual(candidate.heightMeters, 0.5, accuracy: 1e-4)
        XCTAssertNil(candidate.widthDirection)
    }

    func testTwoSightingsWithoutADirectionAreStillComparedAsTheyCome() {
        // Neither says how it is turned, so nothing allows to take them for one vent.
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(width: 0.9, height: 0.3, direction: nil, at: 0))
        tracker.ingest(observation(width: 0.3, height: 0.9, direction: nil, at: 1))
        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testVentOfAnotherSizeIsNotTakenInBecauseItHasNoDirection() {
        var tracker = HVACCandidateTracker()
        for index in 0..<3 {
            tracker.ingest(observation(width: 0.3, height: 0.3, direction: alongWidth, at: Double(index)))
        }
        tracker.ingest(observation(width: 1.2, height: 1.2, direction: nil, at: 3))
        XCTAssertEqual(tracker.candidates.count, 2)
    }

    func testRejectedCandidateReportsTheSizeOfTheSightingsWithADirection() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(width: 0.6, height: 0.4, direction: nil, at: 0))
        tracker.ingest(observation(width: 0.4, height: 0.6, direction: alongWidth, at: 1))
        let id = try XCTUnwrap(tracker.candidates.first?.id)
        let rejected = try XCTUnwrap(tracker.reject(candidateID: id, at: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(rejected.widthMeters, 0.4, accuracy: 1e-4)
        XCTAssertEqual(rejected.heightMeters, 0.6, accuracy: 1e-4)
    }
}
