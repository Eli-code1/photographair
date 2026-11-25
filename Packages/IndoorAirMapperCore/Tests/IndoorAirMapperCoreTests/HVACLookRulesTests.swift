import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 67 (review C, findings 2 and 3): in the owner's rooms a round ceiling thing (look 0.45) got
/// a dashed outline and the drum pedals (look 0.16) were a floor register to the detector at 0.98.
/// A likely outline needs a look of 0.5 when a look exists, and the detector's points need a look
/// of 0.3. Without a look everything is as before.
final class HVACLookRulesTests: XCTestCase {
    private func vent(
        sightings: Int, seenByDetector: Int = 0, confidence: Double? = nil, status: HVACCandidateStatus = .stable,
        ventLook: Double? = nil
    ) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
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

    // MARK: Point 1, a likely outline needs a look of 0.5 when a look exists

    func testTheLikelyLookIsTheControllersNumber() {
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumLook, 0.5)
    }

    func testALikelyOutlineNeedsALookOfOneHalfWhenALookExists() {
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 5, ventLook: 0.5), level: .medium), "0.5 is enough")
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 5, ventLook: 0.55), level: .medium), "485C1AD3, 0.55")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 5, ventLook: 0.49), level: .medium), "just under is not")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 5, ventLook: 0.45), level: .medium), "the round ceiling thing, AB71B842")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 14, ventLook: 0.16), level: .high), "the drum pedals, 1C9EFDDB")
    }

    func testWithoutALookTheLikelyRuleIsAsBefore() {
        // Task 85: without a look the vent model has to have seen it (HVACOutlineNeedsTheModelTests).
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 4, seenByDetector: 2), level: .medium))
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 4, seenByDetector: 2, ventLook: .nan), level: .medium), "a look that is not a number is no look")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 4, ventLook: .nan), level: .medium), "and then the vent model decides")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 3), level: .medium))
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 4), level: .low))
    }

    func testTheSureRuleIsUnchangedByTheLook() {
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 8, ventLook: 0.5), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 8, ventLook: 0.49), level: .high))
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 12, seenByDetector: 2), level: .high), "task 85: the vent model saw it")
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 12), level: .high), "task 85: the rectangle search alone")
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 11), level: .high))
    }

    func testTheScanDrawsNoDashedOutlineForALowLook() throws {
        let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let round = vent(sightings: 5, ventLook: 0.45)
        let drawn = VentHighlightPlanner.scanHighlights(candidates: [round], isSure: { _ in false }, level: { _ in .medium }, camera: camera, marked: [])
        XCTAssertTrue(drawn.isEmpty)
    }

    // MARK: Point 2, the detector's points and its likely rule need the look

    func testTheDetectorsLookIsTheControllersNumber() {
        XCTAssertEqual(HVACDetectorSettings.minimumLookForPoints, 0.3)
    }

    func testTheDetectorsPointsDoNotCountUnderALookOfPointThree() {
        let scorer = HVACCandidateScorer()
        func points(_ look: Double?) -> Int? {
            scorer.score(vent(sightings: 14, seenByDetector: 26, confidence: 0.98, ventLook: look), context: RoomSpatialContext()).components["ventDetector"]
        }
        XCTAssertNil(points(0.16), "the drum pedals, 1C9EFDDB")
        XCTAssertNil(points(0.29), "just under is not")
        XCTAssertEqual(points(0.3), 20)
        XCTAssertEqual(points(0.85), 20)
        XCTAssertEqual(points(nil), 20, "without a look as before")
        XCTAssertEqual(points(.nan), 20, "a look that is not a number is no look")
    }

    func testThePedalsLoseTheDetectorsPointsAndNothingElse() {
        let scorer = HVACCandidateScorer()
        let pedals = scorer.score(vent(sightings: 14, seenByDetector: 26, confidence: 0.98, ventLook: 0.16), context: RoomSpatialContext())
        let noDetector = scorer.score(vent(sightings: 14, ventLook: 0.16), context: RoomSpatialContext())
        XCTAssertEqual(pedals.total, noDetector.total)
    }

    func testTheDetectorsLikelyRuleNeedsALookOfOneHalfWhenALookExists() {
        XCTAssertTrue(HVACLikelyCandidateRule.detectorSaysLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.6)), "without a look as before")
        XCTAssertTrue(HVACLikelyCandidateRule.detectorSaysLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.6, ventLook: 0.5)))
        XCTAssertFalse(HVACLikelyCandidateRule.detectorSaysLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.98, ventLook: 0.49)))
        XCTAssertTrue(HVACLikelyCandidateRule.detectorSaysLikely(vent(sightings: 2, seenByDetector: 2, confidence: 0.6, ventLook: .nan)))
        let early = vent(sightings: 2, seenByDetector: 2, confidence: 0.9, status: .tracking, ventLook: 0.6)
        let unlike = vent(sightings: 2, seenByDetector: 2, confidence: 0.9, status: .tracking, ventLook: 0.45)
        XCTAssertEqual(HVACLikelyCandidateRule.earlyDetectorCandidates([early, unlike]).map(\.id), [early.id])
    }
}
