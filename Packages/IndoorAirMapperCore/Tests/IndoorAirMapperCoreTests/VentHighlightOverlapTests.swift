import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 82 (the owner, 2026-11-24, after two scans with the new model: "can you prevent overlapping boundary boxes, just
/// show one"): outlines that cover the same spot in the picture are drawn once. The one kept is the marked one, else
/// a sure one over a likely one, else the bigger one (the whole vent rather than a slat of it).
final class VentHighlightOverlapTests: XCTestCase {
    private func vent(_ x: Float, size: Float = 0.6, sightings: Int = 36) -> HVACCandidate {
        var candidate = HVACCandidate(
            id: UUID(), center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: size, heightMeters: size, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        // Task 85: a vent the vent model saw, since nothing is outlined without the model's sightings.
        candidate.seenByDetector = HVACLikelyCandidateConstants.minimumModelSightingsForOutline
        return candidate
    }

    private let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    private func drawn(_ candidates: [HVACCandidate], sure: Set<UUID>, marked: [UUID] = []) -> [UUID] {
        VentHighlightPlanner.scanHighlights(
            candidates: candidates, isSure: { sure.contains($0.id) }, level: { _ in .medium }, camera: camera, marked: marked
        ).map(\.candidateID)
    }

    func testASlatInsideAVentIsNotDrawnAgain() {
        let whole = vent(0, size: 0.6)
        let slat = vent(0.05, size: 0.15)
        XCTAssertEqual(drawn([slat, whole], sure: [whole.id, slat.id]), [whole.id], "the bigger one, the whole vent")
    }

    func testTwoBoxesOnTheSameVentShowOnce() {
        let rectangle = vent(0, size: 0.6)
        let detector = vent(0.04, size: 0.55)
        XCTAssertEqual(drawn([rectangle, detector], sure: [rectangle.id, detector.id]).count, 1)
    }

    func testASureOneWinsOverALikelyOneOnTheSameSpot() {
        let likelyBig = vent(0, size: 0.6, sightings: 6)
        let sureSmall = vent(0.02, size: 0.4)
        XCTAssertEqual(drawn([likelyBig, sureSmall], sure: [sureSmall.id]), [sureSmall.id])
    }

    func testAMarkedOneIsAlwaysKept() {
        let sure = vent(0, size: 0.6)
        let markedSlat = vent(0.05, size: 0.2, sightings: 2)
        XCTAssertEqual(drawn([sure, markedSlat], sure: [sure.id], marked: [markedSlat.id]), [markedSlat.id], "what was tapped stays, the other on the same spot goes")
    }

    func testVentsSideBySideAreAllDrawn() {
        let left = vent(-0.4, size: 0.5)
        let right = vent(0.4, size: 0.5)
        XCTAssertEqual(Set(drawn([left, right], sure: [left.id, right.id])), [left.id, right.id])
    }

    func testTheOverlapRule() {
        // Half of the smaller one's area under the other one counts as the same spot.
        let big: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(100, 0), SIMD2(100, 100), SIMD2(0, 100)]
        let inside: [SIMD2<Float>] = [SIMD2(10, 10), SIMD2(30, 10), SIMD2(30, 30), SIMD2(10, 30)]
        let halfOver: [SIMD2<Float>] = [SIMD2(90, 0), SIMD2(110, 0), SIMD2(110, 20), SIMD2(90, 20)]
        let apart: [SIMD2<Float>] = [SIMD2(120, 0), SIMD2(140, 0), SIMD2(140, 20), SIMD2(120, 20)]
        XCTAssertTrue(VentHighlightPlanner.coversTheSameSpot(big, inside))
        XCTAssertTrue(VentHighlightPlanner.coversTheSameSpot(big, halfOver))
        XCTAssertFalse(VentHighlightPlanner.coversTheSameSpot(big, apart))
    }
}
