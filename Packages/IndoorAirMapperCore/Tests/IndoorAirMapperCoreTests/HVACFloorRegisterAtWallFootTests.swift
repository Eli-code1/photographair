import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 65 (review C, finding 4): a floor register at the foot of a wall was given the wall's
/// direction by the near-floor rule, so the airflow threw it level. A candidate whose normal points
/// up, within 0.20 m of a wall and 0.25 m of the floor, is a floor register and keeps the floor's
/// direction. The review's register, moved into a made-up room 4 by 3 by 2.5 m (walls at x = -2
/// and 2, z = -1.5 and 1.5; the owner's data never enters the repository): it was saved 0.075 m
/// above the floor and 0.012 m from the wall, 0.32 by 0.07 m; the detector's candidate of it was
/// 0.094 m above the floor and 0.05 m from the wall with the normal 0.67 up and 0.74 toward the room.
/// Task b115: the saved register was a rectangle candidate (four corners) whose normal was not kept,
/// the other was the detector's box; each candidate here is a detector box laid on its center hit, so
/// it pins what an untrusted reading does. The four-corner reading of the register is in
/// SlantedLowVentTests (fix round 2: its views disagree, so it stays flat). A slant measured at four corners is a slanted face low on the wall and keeps its
/// slant there (SlantedLowVentTests).
final class HVACFloorRegisterAtWallFootTests: XCTestCase {
    private func rules() throws -> HVACCandidateRoomRules {
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date
        )
        return try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
    }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.32, height: Float = 0.07) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 21, positionSpreadMeters: 0.13,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.66, firstSeen: 0, lastSeen: 5, status: .stable
        )
        made.boxSource = .detectorPlane
        made.seenByDetector = 21
        made.centerHitSightings = 21
        return made
    }

    private func assertOnTheFloor(_ candidate: HVACCandidate, _ message: String, file: StaticString = #filePath, line: UInt = #line) throws {
        guard case .kept(let place) = try rules().verdict(for: candidate) else { return XCTFail("kept: \(message)", file: file, line: line) }
        XCTAssertEqual(place.surface, .floor, message, file: file, line: line)
        XCTAssertEqual(place.normal.simd, SIMD3(0, 1, 0), message, file: file, line: line)
    }

    private func assertOnAWall(_ candidate: HVACCandidate, _ message: String, file: StaticString = #filePath, line: UInt = #line) throws {
        guard case .kept(let place) = try rules().verdict(for: candidate), case .wall = place.surface else {
            return XCTFail("on a wall: \(message)", file: file, line: line)
        }
        XCTAssertEqual(place.normal.y, 0, accuracy: 1e-4, message, file: file, line: line)
    }

    /// The saved register: seen grazing, its measured normal faced the wall within 35 degrees and the
    /// old rule gave it the wall. It points up (half up), so it is a floor register.
    func testTheReviewsRegisterAtTheWallFootKeepsTheFloorsDirection() throws {
        let register = candidate(at: SIMD3(0.5, 0.075, -1.488), normal: SIMD3(0, 0.5, 0.866))
        try assertOnTheFloor(register, "the register at the wall foot lies in the floor")
    }

    /// The detector's candidate of the same register stays on the floor too.
    func testTheDetectorsCandidateOfThatRegisterIsOnTheFloor() throws {
        let box = candidate(at: SIMD3(0.55, 0.094, -1.45), normal: SIMD3(0.05, 0.674, 0.737), width: 0.37, height: 0.24)
        try assertOnTheFloor(box, "the detector's candidate of the register")
    }

    /// The new reach: up to 0.25 m above the floor and 0.20 m from the wall.
    func testARegisterUpToAQuarterMetreHighAndTwentyCentimetresFromTheWallIsOnTheFloor() throws {
        let register = candidate(at: SIMD3(-0.5, 0.20, -1.35), normal: SIMD3(0, 0.6, 0.8))
        try assertOnTheFloor(register, "0.20 m high, 0.15 m from the wall")
        let side = candidate(at: SIMD3(1.82, 0.24, 0.3), normal: SIMD3(-0.7, 0.71, 0))
        try assertOnTheFloor(side, "0.24 m high, 0.18 m from the wall at x 2")
    }

    /// What stays as it was: a return at the foot of a wall whose normal is near level, a register
    /// too far from a wall or too high, and a candidate on a wall higher up.
    func testWhatDoesNotPointUpOrIsTooFarStaysAsBefore() throws {
        let lowReturn = candidate(at: SIMD3(-0.5, 0.12, 1.47), normal: SIMD3(0, 0.3, -1), width: 0.36, height: 0.14)
        try assertOnAWall(lowReturn, "a return at the wall foot, its normal 0.29 up")
        let rules = try rules()
        let farFromAWall = candidate(at: SIMD3(0, 0.20, 0), normal: SIMD3(0, 0.6, 0.8))
        XCTAssertEqual(rules.verdict(for: farFromAWall), .setAside(.notOnARoomSurface), "in the middle of the room, 0.20 m up")
        let tooHigh = candidate(at: SIMD3(-0.5, 0.30, -1.35), normal: SIMD3(0, 0.6, 0.8))
        XCTAssertEqual(rules.verdict(for: tooHigh), .setAside(.notOnARoomSurface), "0.30 m up")
        let tooFar = candidate(at: SIMD3(-0.5, 0.20, -1.25), normal: SIMD3(0, 0.6, 0.8))
        XCTAssertEqual(rules.verdict(for: tooFar), .setAside(.notOnARoomSurface), "0.25 m from the wall")
    }

    /// The list keeps the floor's direction for it, so the airflow throws it up, not level.
    func testTheSelectionGivesTheRegisterTheFloorsNormal() throws {
        let register = candidate(at: SIMD3(0.5, 0.075, -1.488), normal: SIMD3(0, 0.5, 0.866))
        let selection = HVACCandidateSelection.select([register], rules: try rules())
        XCTAssertEqual(selection.kept.first?.normal.simd, SIMD3(0, 1, 0))
    }
}
