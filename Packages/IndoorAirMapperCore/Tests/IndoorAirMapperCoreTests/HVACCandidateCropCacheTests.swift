import XCTest
import simd
@testable import IndoorAirMapperCore

final class HVACCandidateCropCacheTests: XCTestCase {
    private func candidate(at center: SIMD3<Float>) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: 1, positionSpreadMeters: 0,
            meanPlaneFitErrorMeters: 0, firstSeen: 0, lastSeen: 0, status: .tracking
        )
    }

    func testCropGoesToTheCandidateThatAbsorbedTheObservation() {
        let near = candidate(at: SIMD3(0, 3, 0))
        let far = candidate(at: SIMD3(2, 3, 0))
        var cache = HVACCandidateCropCache<String>()
        cache.store("crop-a", observationCenter: SIMD3(0.05, 3, 0), candidates: [far, near])
        XCTAssertEqual(cache.crop(for: near.id), "crop-a")
        XCTAssertNil(cache.crop(for: far.id))
    }

    /// Spec §150: at most ONE crop per tracked candidate. A newer crop replaces the older one.
    func testNewerCropReplacesOlderOne() {
        let vent = candidate(at: SIMD3(0, 3, 0))
        var cache = HVACCandidateCropCache<String>()
        cache.store("old", observationCenter: SIMD3(0, 3, 0), candidates: [vent])
        cache.store("new", observationCenter: SIMD3(0.02, 3, 0), candidates: [vent])
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.crop(for: vent.id), "new")
    }

    /// An observation that was suppressed (near a rejected spot) belongs to no candidate, so its crop is dropped.
    func testCropWithNoMatchingCandidateIsNotKept() {
        var cache = HVACCandidateCropCache<String>()
        cache.store("orphan", observationCenter: SIMD3(0, 3, 0), candidates: [candidate(at: SIMD3(3, 3, 0))])
        XCTAssertEqual(cache.count, 0)
    }

    func testCropsOfCandidatesThatAreGoneAreDropped() {
        let kept = candidate(at: SIMD3(0, 3, 0))
        let pruned = candidate(at: SIMD3(2, 3, 0))
        var cache = HVACCandidateCropCache<String>()
        cache.store("a", observationCenter: kept.center.simd, candidates: [kept, pruned])
        cache.store("b", observationCenter: pruned.center.simd, candidates: [kept, pruned])
        cache.retainOnly(candidateIDs: [kept.id])
        XCTAssertEqual(cache.count, 1)
        XCTAssertNil(cache.crop(for: pruned.id))
        XCTAssertEqual(cache.removeCrop(for: kept.id), "a")
        XCTAssertEqual(cache.count, 0)
    }
}
