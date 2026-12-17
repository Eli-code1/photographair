import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 58: the candidates that are likely vents get a dashed outline during the scan too, more
/// visible the more often they were seen.
final class HVACLikelyCandidateTests: XCTestCase {
    /// Task 85: a vent the vent model saw twice, since nothing is outlined without the model's sightings.
    private func vent(_ x: Float = 0, sightings: Int = 4, id: UUID = UUID()) -> HVACCandidate {
        var candidate = HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        candidate.seenByDetector = HVACLikelyCandidateConstants.minimumModelSightingsForOutline
        return candidate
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

    // MARK: - Task 77: a middling look passes when the detector is sure

    func testAMiddlingLookPassesWhenTheDetectorIsSure() {
        // (name, look, detector confidence, detector sightings, observations, expected likely, expected sure)
        let cases: [(String, Double, Double, Int, Int, Bool, Bool)] = [
            ("return grille above the TV", 0.35, 0.95, 23, 188, true, true),
            ("wooden floor", 0.08, 0.99, 60, 200, false, false),
            ("drum pedal", 0.12, 0.92, 12, 40, false, false),
            ("rug", 0.16, 0.90, 15, 50, false, false),
            ("photo collage", 0.21, 0.93, 11, 30, false, false),
            ("junk five", 0.25, 0.95, 20, 60, false, false),
            ("junk six", 0.29, 0.97, 30, 90, false, false),
            ("middling look, too few detector sightings", 0.4, 0.95, 3, 40, false, false),
            ("middling look, detector not sure", 0.4, 0.85, 20, 40, false, false),
        ]
        for (name, look, confidence, detectorSightings, observations, likely, sure) in cases {
            var candidate = vent(sightings: observations)
            candidate.ventLook = look
            candidate.detectorConfidence = confidence
            candidate.seenByDetector = detectorSightings
            XCTAssertEqual(HVACLikelyCandidateRule.isLikely(candidate, level: .high), likely, "likely: \(name)")
            XCTAssertEqual(HVACSureCandidateRule.isSure(candidate, level: .high), sure, "sure: \(name)")
        }
    }

    func testTheMiddleBandNumbers() {
        XCTAssertEqual(HVACLikelyCandidateConstants.middlingLookMinimumDetectorConfidence, 0.9)
        XCTAssertEqual(HVACLikelyCandidateConstants.middlingLookMinimumDetectorSightings, 10)
    }

    func testTheSureRuleStillWantsEightSightingsInTheMiddleBand() {
        var candidate = vent(sightings: 7)
        candidate.ventLook = 0.35
        candidate.detectorConfidence = 0.95
        candidate.seenByDetector = 10
        XCTAssertFalse(HVACSureCandidateRule.isSure(candidate, level: .high))
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(candidate, level: .high))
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
        // Task 82: small and far enough apart that no two outlines cover the same spot (they would be drawn once).
        func small(_ x: Float, _ z: Float, sightings: Int) -> HVACCandidate {
            var candidate = vent(x, sightings: sightings)
            candidate.center = CodableVector3(x: x, y: 2.7, z: z)
            candidate.widthMeters = 0.3
            candidate.heightMeters = 0.3
            return candidate
        }
        let sure = [(0, 0), (0.45, 0), (-0.45, 0)].map { small(Float($0.0), Float($0.1), sightings: 36) }
        let likely = [(0, 0.5), (0.45, 0.5), (-0.45, 0.5), (0, -0.5), (0.45, -0.5)].map { small(Float($0.0), Float($0.1), sightings: 5) }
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
        XCTAssertTrue(highlights.contains { $0.candidateID == candidates[0].id }, "the vent seen 36 times is drawn")
        XCTAssertFalse(highlights.contains { $0.candidateID == candidates[1].id }, "seen once is neither")
    }
}
