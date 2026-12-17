import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 85 (the owner's scan with build 96, 2026-11-24): a poster and a framed picture were outlined during the scan although
/// the vent model never saw them. Apple's rectangle search finds anything rectangular; until build 88 the MobileCLIP
/// look had to agree before a rectangle was outlined, and since the look went nothing took its place. Now the vent
/// model has to agree: without a look, a candidate is outlined during the scan only when the model saw it at least
/// `HVACLikelyCandidateConstants.minimumModelSightingsForOutline` times. Nothing leaves the list after the scan.
final class HVACOutlineNeedsTheModelTests: XCTestCase {
    private func candidate(_ x: Float = 0, sightings: Int = 26, modelSightings: Int = 0, confidence: Double? = nil, look: Double? = nil) -> HVACCandidate {
        var c = HVACCandidate(
            id: UUID(), center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.5, heightMeters: 0.6, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.2, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        c.seenByDetector = modelSightings
        c.detectorConfidence = confidence
        c.ventLook = look
        return c
    }

    func testTheNumber() {
        XCTAssertEqual(HVACLikelyCandidateConstants.minimumModelSightingsForOutline, 2)
    }

    func testARectangleTheModelNeverSawIsNotOutlined() {
        // The poster: seen 26 times by the rectangle search, never by the model.
        let poster = candidate(sightings: 26)
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(poster, level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(poster, level: .high))
    }

    func testOneSightingByTheModelIsNotEnough() {
        let once = candidate(sightings: 26, modelSightings: 1, confidence: 0.7)
        XCTAssertFalse(HVACLikelyCandidateRule.isLikely(once, level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(once, level: .high))
    }

    func testWhatTheModelSawIsOutlinedAsBefore() {
        let vent = candidate(sightings: 26, modelSightings: 2, confidence: 0.55)
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(vent, level: .medium))
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent, level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(candidate(sightings: 11, modelSightings: 11, confidence: 0.9), level: .high), "the sure rule still asks for 12 sightings")
    }

    func testAnOlderCandidateWithALookKeepsItsOwnRule() {
        // Files from before build 88 carry a MobileCLIP look; that look still decides for them.
        let looked = candidate(sightings: 26, look: 0.9)
        XCTAssertTrue(HVACLikelyCandidateRule.isLikely(looked, level: .medium))
        XCTAssertTrue(HVACSureCandidateRule.isSure(looked, level: .high))
    }

    func testThePlannerDrawsOnlyWhatTheModelSaw() {
        let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let poster = candidate(-0.5, sightings: 26)
        let vent = candidate(0.5, sightings: 26, modelSightings: 12, confidence: 0.8)
        let drawn = VentHighlightPlanner.scanHighlights(
            candidates: [poster, vent], isSure: { HVACSureCandidateRule.isSure($0, level: .high) }, level: { _ in .high },
            camera: camera, marked: []
        ).map(\.candidateID)
        XCTAssertEqual(drawn, [vent.id])
    }

    func testATappedOneStaysDrawnSoItsMarkCanBeTakenBack() {
        let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let poster = candidate(sightings: 26)
        let drawn = VentHighlightPlanner.scanHighlights(
            candidates: [poster], isSure: { _ in false }, level: { _ in .high }, camera: camera, marked: [poster.id]
        ).map(\.candidateID)
        XCTAssertEqual(drawn, [poster.id])
    }
}
