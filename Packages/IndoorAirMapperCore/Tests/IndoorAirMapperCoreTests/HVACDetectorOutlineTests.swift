import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 60, point 2: the outlines during the scan follow the trained detector. A candidate the
/// detector saw twice with a best confidence of 0.6 is likely, whatever its sightings; the sure rule
/// is unchanged; the folded Why says when the detector's points count.
final class HVACDetectorOutlineTests: XCTestCase {
    private func vent(
        sightings: Int, seenByDetector: Int = 0, confidence: Double? = nil, status: HVACCandidateStatus = .stable,
        x: Float = 0, ventLook: Double? = nil
    ) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: status,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        made.seenByDetector = seenByDetector
        made.detectorConfidence = confidence
        if seenByDetector > 0 { made.shape = .square; made.source = .detector }
        made.ventLook = ventLook
        return made
    }

    func testTheNumbersAreTheControllers() {
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumDetectorSightings, 2)
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumDetectorConfidence, 0.6)
        // Unchanged.
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumSightings, 4)
        XCTAssertEqual(HVACSureCandidateConstants.minimumSightingsWithLook, 8)
    }

    func testTwoSightingsOfTheDetectorAtPointSixAreLikely() {
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.6), level: .medium))
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.95), level: .high))
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 1, seenByDetector: 1, confidence: 0.9), level: .medium), "one sighting is not")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.55), level: .medium), "0.55 is not")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 3, seenByDetector: 0), level: .medium), "rectangles still need 4")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.9), level: .low), "the score still has a say")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 2, seenByDetector: 2, confidence: .nan), level: .medium))
        XCTAssertTrue(HVACLikelyCandidateRule.detectorSaysLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.6)))
        XCTAssertFalse(HVACLikelyCandidateRule.detectorSaysLikely(vent(sightings: 2, seenByDetector: 2)))
    }

    func testTheSureRuleIsUnchanged() {
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 2, seenByDetector: 2, confidence: 1.0, ventLook: 1.0), level: .high))
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 8, seenByDetector: 2, confidence: 1.0, ventLook: 0.5), level: .high))
    }

    /// Candidates that are not stable yet reach the outlines only through the detector.
    func testTheScanOffersCandidatesTheDetectorSaysAreLikelyBeforeTheyAreStable() {
        let early = vent(sightings: 2, seenByDetector: 2, confidence: 0.7, status: .tracking, x: 1)
        let weak = vent(sightings: 2, seenByDetector: 2, confidence: 0.55, status: .tracking, x: 2)
        let once = vent(sightings: 1, seenByDetector: 1, confidence: 0.95, status: .tracking, x: 3)
        let rectangle = vent(sightings: 3, status: .tracking, x: 4)
        let stable = vent(sightings: 6, seenByDetector: 3, confidence: 0.8, status: .stable, x: 5)
        let early2 = HVACLikelyCandidateRule.earlyDetectorCandidates([early, weak, once, rectangle, stable])
        XCTAssertEqual(early2.map(\.id), [early.id], "stable ones are offered as before, the rest wait")
    }

    func testAScanDrawsTheDetectorsEarlyCandidateDashed() throws {
        let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let early = vent(sightings: 2, seenByDetector: 2, confidence: 0.9, status: .tracking)
        let highlights = VentHighlightPlanner.scanHighlights(
            candidates: [early], isSure: { _ in false }, level: { _ in .medium }, camera: camera, marked: []
        )
        let drawn = try XCTUnwrap(highlights.first)
        XCTAssertEqual(drawn.style, .likely)
        XCTAssertEqual(drawn.opacity, HVACLikelyCandidateConstants.faintestOpacity, accuracy: 1e-9)
    }

    /// With the detector's points a candidate seen twice can reach medium on a first scan.
    func testTheDetectorsPointsCanCarryAnEarlyCandidateToMedium() {
        let scorer = HVACCandidateScorer()
        let without = scorer.score(vent(sightings: 2), context: RoomSpatialContext())
        let with = scorer.score(vent(sightings: 2, seenByDetector: 2, confidence: 0.9), context: RoomSpatialContext())
        XCTAssertEqual(with.total - without.total, 20)
    }

    // MARK: - Why

    func testWhySaysTheDetectorWhenItsPointsAreAmongTheStrongest() {
        XCTAssertEqual(HVACCandidateWhy.seenByTheVentDetector, "Seen by the vent detector")
        XCTAssertTrue(HVACCandidateWhy.allReasons.contains(HVACCandidateWhy.seenByTheVentDetector))
        let strong = HVACCandidateScore(total: 70, level: .high, surfaceContext: .ceiling, components: [
            "rectangleDetection": 20, "ceilingLocation": 25, "ventDetector": 20, "stableOverTime": 15, "plausibleDimensions": 10,
        ])
        XCTAssertEqual(HVACCandidateWhy.reasons(for: strong), ["On the ceiling", "Seen by the vent detector", "Steady over time"])
        let weak = HVACCandidateScore(total: 70, level: .high, surfaceContext: .ceiling, components: [
            "rectangleDetection": 20, "ceilingLocation": 25, "ventDetector": 3, "stableOverTime": 15, "plausibleDimensions": 10,
        ])
        XCTAssertFalse(HVACCandidateWhy.reasons(for: weak).contains(HVACCandidateWhy.seenByTheVentDetector), "not among the three")
        XCTAssertEqual(AppMessage.settingsCandidateReasons.kind, .information)
        XCTAssertTrue(AppMessage.settingsCandidateReasons.texts.contains("Seen by the vent detector"))
    }

    // MARK: - The self tests' lines

    func testTheOutlinesAreCountedBySource() {
        let outlined = [
            vent(sightings: 2, seenByDetector: 2, confidence: 0.7), vent(sightings: 9), vent(sightings: 9, seenByDetector: 1, confidence: 0.5),
            vent(sightings: 5),
        ]
        XCTAssertEqual(HVACOutlineSources.line(label: "on", outlined: outlined), "scanOverlay overlay=on outlinedBySource detector=2 rectanglesOnly=2")
        XCTAssertEqual(HVACOutlineSources.line(label: "off", outlined: []), "scanOverlay overlay=off outlinedBySource detector=0 rectanglesOnly=0")
    }

    func testTheHvacLineSaysTheDetectorPointsGiven() {
        let candidates = [
            vent(sightings: 9, seenByDetector: 3, confidence: 0.9), vent(sightings: 9, seenByDetector: 1, confidence: 0.7),
            vent(sightings: 9, seenByDetector: 1, confidence: 0.5), vent(sightings: 9),
        ]
        XCTAssertEqual(
            HVACOutlineSources.detectorPointsLine(candidates: candidates, context: RoomSpatialContext()),
            // task 80: points from 0.5 to 0.75, so 0.9 gives 20, 0.7 gives 16 and 0.5 gives none
            "hvac detectorPoints candidates=4 seenByDetector=3 given=2 total=36 max=20"
        )
    }
}
