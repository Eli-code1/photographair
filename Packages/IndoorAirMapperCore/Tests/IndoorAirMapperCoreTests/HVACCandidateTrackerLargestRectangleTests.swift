import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 36: the owner's wooden floor register is 0.31 by 0.07 m and was measured 0.07 by 0.16 m.
/// The camera sees its slat groups as rectangles of their own. A candidate seen many times keeps
/// the largest rectangle it saw consistently, not the mean of the partial ones.
final class HVACCandidateTrackerLargestRectangleTests: XCTestCase {
    private let registerCenter = SIMD3<Float>(0.5, 0.01, -1.4)

    private func sighting(_ center: SIMD3<Float>, width: Float, height: Float = 0.07, at timestamp: TimeInterval) -> HVACWorldObservation {
        HVACWorldObservation(
            center: center, normal: SIMD3(0, 1, 0), widthMeters: width, heightMeters: height,
            planeFitErrorMeters: 0.005, visionConfidence: 0.9, grilleScore: 0.5, timestamp: timestamp,
            widthDirection: SIMD3(1, 0, 0)
        )
    }

    /// 50 sightings: 35 of the left or the right half (0.15 m long, centers 8 cm off), 15 of the whole.
    private func registerSeenInParts() -> [HVACWorldObservation] {
        (0..<50).map { index in
            let time = TimeInterval(index) * 0.5
            if [2, 5, 8].contains(index % 10) {
                return sighting(registerCenter, width: 0.31, at: time)
            }
            let side: Float = index % 2 == 0 ? -0.08 : 0.08
            return sighting(registerCenter + SIMD3(side, 0, 0), width: 0.15, at: time)
        }
    }

    func testARegisterSeenFiftyTimesInPartsIsOneCandidateOfItsWholeSize() throws {
        var tracker = HVACCandidateTracker()
        for observation in registerSeenInParts() { tracker.ingest(observation) }

        XCTAssertEqual(tracker.candidates.count, 1, "the whole register and its halves are one thing")
        let register = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(register.observationCount, 50)
        XCTAssertEqual(register.widthMeters, 0.31, accuracy: 0.005)
        XCTAssertEqual(register.heightMeters, 0.07, accuracy: 0.005)
        XCTAssertEqual(simd_distance(register.center.simd, registerCenter), 0, accuracy: 0.01)
        XCTAssertLessThanOrEqual(register.positionSpreadMeters, HVACDetectionConstants.maximumPositionSpreadMeters)
        XCTAssertEqual(register.status, .stable)
    }

    /// A rectangle seen once or twice does not make the size: it may be a mistake.
    func testALargerRectangleSeenOnlyTwiceDoesNotSetTheSize() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<20 {
            tracker.ingest(sighting(registerCenter, width: 0.31, at: TimeInterval(index)))
        }
        tracker.ingest(sighting(registerCenter, width: 0.55, height: 0.12, at: 21))
        tracker.ingest(sighting(registerCenter, width: 0.55, height: 0.12, at: 22))

        let register = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(register.widthMeters, 0.31, accuracy: 0.005)
    }

    /// Seen the same size every time, the size is that size, as before.
    func testAVentSeenTheSameSizeEveryTimeKeepsThatSize() throws {
        var tracker = HVACCandidateTracker()
        let sizes: [Float] = [0.60, 0.61, 0.59, 0.60, 0.62, 0.58]
        for (index, width) in sizes.enumerated() {
            tracker.ingest(sighting(SIMD3(0, 2.9, 0), width: width, height: 0.6, at: TimeInterval(index)))
        }
        let vent = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(vent.widthMeters, 0.60, accuracy: 0.001)
    }
}
