import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 56: the candidates the app is sure of, outlined during the scan.
final class HVACSureCandidateTests: XCTestCase {
    private let room = RoomSpatialContext(floorY: 0, ceilingY: 2.7)

    private func vent(_ x: Float = 0, sightings: Int = 36, look: Double? = nil, id: UUID = UUID()) -> HVACCandidate {
        var candidate = HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        candidate.ventLook = look
        // Task 85: a vent the vent model saw, since nothing is outlined without the model's sightings.
        candidate.seenByDetector = HVACLikelyCandidateConstants.minimumModelSightingsForOutline
        return candidate
    }

    func testTheNumbersAreTheControllersChoice() {
        XCTAssertEqual(HVACSureCandidateConstants.minimumSightingsWithLook, 8)
        XCTAssertEqual(HVACSureCandidateConstants.minimumLook, 0.5)
        XCTAssertEqual(HVACSureCandidateConstants.minimumSightingsWithoutLook, 12)
    }

    func testOnlyHighConfidenceIsSure() {
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(look: 1.0), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(look: 1.0), level: .medium), "the register of Test, but only medium")
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(look: 1.0), level: .low))
    }

    func testWithALookEightSightingsAndALookOfHalf() {
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 8, look: 0.5), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 7, look: 0.5), level: .high), "seen too few times")
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 36, look: 0.49), level: .high), "does not look enough like a vent")
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 36, look: 0.0), level: .high), "a picture")
    }

    func testWithoutALookTwelveSightings() {
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 12), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 11), level: .high))
        XCTAssertFalse(HVACSureCandidateRule.isSure(vent(sightings: 11, look: .nan), level: .high), "a look that is no number is no look")
        XCTAssertTrue(HVACSureCandidateRule.isSure(vent(sightings: 12, look: .infinity), level: .high))
    }

    func testTheRoomsCandidatesAreScoredAndOnlyTheSureOnesStay() {
        let register = vent(0, sightings: 36, look: 1.0)
        let picture = vent(1, sightings: 36, look: 0.0)
        let seenOnce = vent(2, sightings: 5, look: 1.0)
        let sure = HVACSureCandidateRule.sure([register, picture, seenOnce], context: room)
        XCTAssertEqual(sure.map(\.id), [register.id])
    }

    // MARK: - The planner draws only the sure ones

    /// Low in the room, looking straight up at the ceiling.
    private let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    func testThePlannerOutlinesOnlySureCandidates() {
        let sure = vent(0, sightings: 36, look: 1.0)
        let unsure = vent(0.8, sightings: 36, look: 0.1)
        let highlights = VentHighlightPlanner.scanHighlights(candidates: [sure, unsure], context: room, camera: camera, marked: [])
        // Task 58: the unsure one may still be outlined as likely, dashed, after the sure one.
        XCTAssertEqual(highlights.first?.candidateID, sure.id)
        XCTAssertEqual(highlights.filter { $0.style == .sure }.map(\.candidateID), [sure.id])
    }

    func testAtMostSixSureOnes() {
        // Task 82: small vents in a grid, so no two outlines cover the same spot (they would be drawn once).
        let spots: [(Float, Float)] = [(0, 0), (0.45, 0), (-0.45, 0), (0, 0.5), (0.45, 0.5), (-0.45, 0.5), (0, -0.5)]
        let candidates = spots.map { spot -> HVACCandidate in
            var candidate = vent(spot.0, sightings: 36, look: 1.0)
            candidate.center = CodableVector3(x: spot.0, y: 2.7, z: spot.1)
            candidate.widthMeters = 0.3
            candidate.heightMeters = 0.3
            return candidate
        }
        XCTAssertEqual(VentHighlightPlanner.scanHighlights(candidates: candidates, context: room, camera: camera, marked: []).count, 6)
    }

    func testAMarkedCandidateStaysDrawnSoItsMarkCanBeTakenBack() {
        let marked = vent(0.8, sightings: 36, look: 0.1)
        let highlights = VentHighlightPlanner.scanHighlights(candidates: [marked], context: room, camera: camera, marked: [marked.id])
        XCTAssertEqual(highlights.map(\.candidateID), [marked.id])
        XCTAssertEqual(highlights.first?.isMarked, true)
    }
}
