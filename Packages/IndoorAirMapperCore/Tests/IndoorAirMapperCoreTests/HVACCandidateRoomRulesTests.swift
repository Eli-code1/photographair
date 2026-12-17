import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 36: a vent is in a wall, in the floor, or in the ceiling of the room model. Made-up rooms
/// built by hand (the owner's data never enters the repository): a room 4 m wide (x -2...2),
/// 3 m long (z -1.5...1.5) and 2.5 m high, a dresser against the wall at x 2, a window in the
/// wall at z -1.5, and a door in the wall at x -2.
final class HVACCandidateRoomRulesTests: XCTestCase {
    private func room() throws -> RoomGeometry {
        let window = try AirflowTestRooms.verticalSurface(.window, center: SIMD3(0, 1.5, -1.5), width: 1.0, height: 1.0, yaw: 0)
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0), width: 0.8, height: 2.0, yaw: .pi / 2)
        let dresser = try AirflowTestRooms.object("storage", center: SIMD3(1.75, 0.4, 0), size: SIMD3(0.5, 0.8, 1.0))
        return RoomGeometry(
            source: .fixture,
            surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [window, door],
            objects: [dresser],
            capturedAt: AirflowTestRooms.date
        )
    }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.30, height: Float = 0.15) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: 10, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    /// Task b115: a detector box laid on its single center hit, whose facing near the floor is not trusted.
    private func centerHit(_ candidate: HVACCandidate) -> HVACCandidate {
        var made = candidate
        made.boxSource = .detectorPlane
        made.seenByDetector = made.observationCount
        made.centerHitSightings = made.observationCount
        return made
    }

    private func rules() throws -> HVACCandidateRoomRules {
        try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
    }

    func testACandidateOnTheDresserIsOut() throws {
        let rules = try rules()
        let front = candidate(at: SIMD3(1.49, 0.5, 0.1), normal: SIMD3(-1, 0, 0))
        let top = candidate(at: SIMD3(1.75, 0.82, 0), normal: SIMD3(0, 1, 0))
        XCTAssertEqual(rules.verdict(for: front), .setAside(.onFurniture))
        XCTAssertEqual(rules.verdict(for: top), .setAside(.onFurniture))
    }

    func testACandidateOnTheWindowIsOut() throws {
        let blinds = candidate(at: SIMD3(0.1, 1.6, -1.46), normal: SIMD3(0, 0, 1), width: 0.97, height: 0.39)
        XCTAssertEqual(try rules().verdict(for: blinds), .setAside(.onWindowOrDoor))
    }

    func testACandidateOnTheDoorIsOut() throws {
        let panel = candidate(at: SIMD3(-1.97, 1.2, 0.1), normal: SIMD3(1, 0, 0))
        XCTAssertEqual(try rules().verdict(for: panel), .setAside(.onWindowOrDoor))
    }

    func testACandidateFortyCentimetersInFrontOfAWallIsOut() throws {
        let box = candidate(at: SIMD3(0.5, 1.2, -1.1), normal: SIMD3(0, 0, 1))
        XCTAssertEqual(try rules().verdict(for: box), .setAside(.notOnARoomSurface))
    }

    func testACandidateAtAWallThatFacesUpIsOut() throws {
        let shelf = candidate(at: SIMD3(0.8, 1.2, -1.45), normal: SIMD3(0, 1, 0))
        XCTAssertEqual(try rules().verdict(for: shelf), .setAside(.facesAwayFromItsSurface))
    }

    func testAReturnHighOnAWallIsKeptOnThatWall() throws {
        let rules = try rules()
        let returnVent = candidate(at: SIMD3(0.9, 2.2, -1.49), normal: SIMD3(0.2, 0, 1))
        guard case .kept(let place) = rules.verdict(for: returnVent), case .wall = place.surface else {
            return XCTFail("a return on the wall is kept on the wall")
        }
    }

    func testAnExhaustFanInTheCeilingIsKept() throws {
        let fan = candidate(at: SIMD3(0.2, 2.46, 0.3), normal: SIMD3(0.1, -1, 0))
        guard case .kept(let place) = try rules().verdict(for: fan) else { return XCTFail("the fan is kept") }
        XCTAssertEqual(place.surface, .ceiling)
    }

    func testACandidateHalfAMeterBelowTheCeilingIsOut() throws {
        let lamp = candidate(at: SIMD3(0.2, 2.0, 0.3), normal: SIMD3(0, -1, 0))
        XCTAssertEqual(try rules().verdict(for: lamp), .setAside(.notOnARoomSurface))
    }

    /// The owner's floor registers read a normal y of 0.37 to 0.66. Near the floor a measured normal that is
    /// not a plane fit through four corners is not trusted: the register lies on the floor and takes
    /// the floor's normal. Task b115: one measured at its corners is a slanted face (SlantedLowVentTests).
    func testAFloorRegisterSeenAtASlantIsOnTheFloorWithTheFloorsNormal() throws {
        let register = centerHit(candidate(at: SIMD3(0.5, 0.07, -1.44), normal: SIMD3(0, 0.62, 0.78), width: 0.31, height: 0.07))
        guard case .kept(let place) = try rules().verdict(for: register) else { return XCTFail("the register is kept") }
        XCTAssertEqual(place.surface, .floor)
        XCTAssertEqual(place.normal.simd, SIMD3(0, 1, 0))
    }

    func testAReturnAtTheFootOfAWallIsOnThatWallWithTheWallsNormal() throws {
        let rules = try rules()
        let lowReturn = centerHit(candidate(at: SIMD3(-0.5, 0.12, 1.47), normal: SIMD3(0, 0.3, -1), width: 0.36, height: 0.14))
        guard case .kept(let place) = rules.verdict(for: lowReturn), case .wall = place.surface else {
            return XCTFail("a return at the foot of a wall is on that wall")
        }
        XCTAssertEqual(place.normal.x, 0, accuracy: 1e-4)
        XCTAssertEqual(place.normal.y, 0, accuracy: 1e-4)
        XCTAssertEqual(place.normal.z, -1, accuracy: 1e-4)
    }

    func testARoomWithoutAModelHasNoRules() {
        XCTAssertNil(HVACCandidateRoomRules(geometry: nil))
        XCTAssertNil(HVACCandidateRoomRules(geometry: RoomGeometry(source: .fixture, capturedAt: AirflowTestRooms.date)))
    }

    func testStairsAreNotFurniture() throws {
        var geometry = try room()
        geometry.objects = [try AirflowTestRooms.object("stairs", center: SIMD3(0, 1.0, -1.0), size: SIMD3(1, 2, 1))]
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
        // Inside the box of the stairs, on the wall behind them.
        let riserReturn = candidate(at: SIMD3(0.3, 0.9, -1.49), normal: SIMD3(0, 0, 1))
        guard case .kept = rules.verdict(for: riserReturn) else { return XCTFail("a vent beside stairs is kept") }
    }

    /// Section 2: the longer side is at least 0.12 m, with or without a room model.
    func testAKnobOfEightCentimetersIsTooSmall() {
        let knob = candidate(at: SIMD3(-1.9, 0.94, 0.2), normal: SIMD3(1, 0, 0), width: 0.08, height: 0.06)
        XCTAssertTrue(HVACCandidateRoomRules.isTooSmall(knob))
        XCTAssertFalse(HVACCandidateRoomRules.isTooSmall(candidate(at: .zero, normal: SIMD3(0, 1, 0), width: 0.31, height: 0.07)))
        XCTAssertFalse(HVACCandidateRoomRules.isTooSmall(candidate(at: .zero, normal: SIMD3(0, 1, 0), width: 0.05, height: 0.12)))
    }
}
