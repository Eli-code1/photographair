import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 58: the candidates that are likely vents get a dashed outline during the scan too, more
/// visible the more often they were seen.
final class HVACLikelyCandidateTests: XCTestCase {
    private func vent(_ x: Float = 0, sightings: Int = 4, id: UUID = UUID()) -> HVACCandidate {
        HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    /// Low in the room, looking straight up at the ceiling.
    private let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    func testTheNumbersAreTheControllersChoice() {
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumSightings, 4)
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumLevel, HVACConfidenceLevel.medium)
        XCTAssertEqual(HVACLikelyCandidateConstants.faintestOpacity, 0.5)
        XCTAssertEqual(HVACLikelyCandidateConstants.fullOpacitySightings, HVACSureCandidateConstants.minimumSightingsWithLook)
        XCTAssertEqual(VentHighlightPlanner.maximumShown, 6)
    }

    func testMediumOrHigherAndSeenFourTimes() {
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 4), level: .medium))
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 4), level: .high))
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 3), level: .medium), "seen too few times")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 40), level: .low), "low is never likely")
    }

    func testTheOpacityGrowsWithTheSightingsFromHalfToFull() {
        XCTAssertEqual(HVACLikelyCandidateRule.opacity(sightings: 4), 0.5, accuracy: 1e-9)
        XCTAssertEqual(HVACLikelyCandidateRule.opacity(sightings: 5), 0.625, accuracy: 1e-9)
        XCTAssertEqual(HVACLikelyCandidateRule.opacity(sightings: 6), 0.75, accuracy: 1e-9)
        XCTAssertEqual(HVACLikelyCandidateRule.opacity(sightings: 8), 1.0, accuracy: 1e-9)
        XCTAssertEqual(HVACLikelyCandidateRule.opacity(sightings: 30), 1.0, accuracy: 1e-9, "never more than full")
        XCTAssertEqual(HVACLikelyCandidateRule.opacity(sightings: 2), 0.5, accuracy: 1e-9, "never less than half")
    }

    // MARK: - The planner during the scan

    func testSureOnesFirstThenLikelyOnes() {
        let likelyInTheMiddle = vent(0, sightings: 6)
        let sureAside = vent(0.8, sightings: 36)
        let neither = vent(-0.6, sightings: 2)
        let levels: [UUID: HVACConfidenceLevel] = [likelyInTheMiddle.id: .medium, sureAside.id: .high, neither.id: .medium]
        let highlights = VentHighlightPlanner.scanHighlights(
            candidates: [likelyInTheMiddle, sureAside, neither],
            isSure: { $0.id == sureAside.id }, level: { levels[$0.id] ?? .low }, camera: camera, marked: []
        )
        XCTAssertEqual(highlights.map(\.candidateID), [sureAside.id, likelyInTheMiddle.id], "the sure one first though the likely one is nearer the middle")
        XCTAssertEqual(highlights.map(\.style), [.sure, .likely])
        XCTAssertEqual(highlights[0].opacity, 1.0)
        XCTAssertEqual(highlights[1].opacity, 0.75, accuracy: 1e-9)
    }

    func testAtMostSixInAll() {
        let sure = [0, 0.3, -0.3].map { vent(Float($0), sightings: 36) }
        let likely = [0.6, -0.6, 0.9, -0.9, 1.1].map { vent(Float($0), sightings: 5) }
        let sureIDs = Set(sure.map(\.id))
        let highlights = VentHighlightPlanner.scanHighlights(
            candidates: likely + sure, isSure: { sureIDs.contains($0.id) }, level: { _ in .medium }, camera: camera, marked: []
        )
        XCTAssertEqual(highlights.count, 6)
        XCTAssertEqual(Set(highlights.prefix(3).map(\.candidateID)), sureIDs, "all sure ones are kept")
        XCTAssertEqual(highlights.dropFirst(3).map(\.style), [.likely, .likely, .likely])
    }

    func testAMarkedOneStaysDrawnWhenItIsNeitherAnyMore() {
        let marked = vent(0.4, sightings: 2)
        let highlights = VentHighlightPlanner.scanHighlights(
            candidates: [marked], isSure: { _ in false }, level: { _ in .low }, camera: camera, marked: [marked.id]
        )
        XCTAssertEqual(highlights.map(\.candidateID), [marked.id])
        XCTAssertEqual(highlights.first?.style, .likely)
        XCTAssertEqual(highlights.first?.opacity, 0.5)
    }

    func testTheRoomsScoreDecides() {
        let room = RoomSpatialContext(floorY: 0, ceilingY: 2.7)
        let candidates = [vent(0, sightings: 36), vent(0.5, sightings: 1)]
        let scorer = HVACCandidateScorer()
        let highlights = VentHighlightPlanner.scanHighlights(candidates: candidates, context: room, scorer: scorer, camera: camera, marked: [])
        for highlight in highlights {
            let candidate = try! XCTUnwrap(candidates.first { $0.id == highlight.candidateID })
            let level = scorer.score(candidate, context: room).level
            XCTAssertTrue(HVACSureCandidateRule.isSure(candidate, level: level) || HVACLikelyCandidateRule.isLikely(candidate, level: level))
            XCTAssertEqual(highlight.style == .sure, HVACSureCandidateRule.isSure(candidate, level: level))
        }
        XCTAssertFalse(highlights.contains { $0.candidateID == candidates[1].id }, "seen once is neither")
    }
}
