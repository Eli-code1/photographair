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
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 4), level: .medium))
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent(sightings: 4, ventLook: .nan), level: .medium), "a look that is not a number is no look")
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 3), level: .medium))
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(vent(sightings: 4), level: .low))
    }

    func testTheSureRuleIsUnchangedByTheLook() {
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 8, ventLook: 0.5), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 8, ventLook: 0.49), level: .high))
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 12), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 11), level: .high))
    }

    func testTheScanDrawsNoDashedOutlineForALowLook() throws {
        let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let round = vent(sightings: 5, ventLook: 0.45)
        let drawn = VentHighlightPlanner.scanHighlights(candidates: [round], isSure: { _ in false }, level: { _ in .medium }, camera: camera, marked: [])
        XCTAssertTrue(drawn.isEmpty)
    }
}
