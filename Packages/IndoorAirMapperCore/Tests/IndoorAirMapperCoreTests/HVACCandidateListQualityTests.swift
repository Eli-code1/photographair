import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 36: the list shows at most 6 candidates, best first, keeps only candidates in a wall,
/// the floor, or the ceiling of the room model, and shows one thing seen twice once. Made-up
/// rooms: 4 m wide (x -2...2), 3 m long (z -1.5...1.5), 2.5 m high, a dresser against the wall
/// at x 2 and a window in the wall at z -1.5.
final class HVACCandidateListQualityTests: XCTestCase {
    private let noAnnotations = RoomAnnotations(roomID: UUID())
    private let english = Locale(identifier: "en_US")

    private func geometry() throws -> RoomGeometry {
        let window = try AirflowTestRooms.verticalSurface(.window, center: SIMD3(0, 1.5, -1.5), width: 1.0, height: 1.0, yaw: 0)
        let dresser = try AirflowTestRooms.object("storage", center: SIMD3(1.75, 0.4, 0), size: SIMD3(0.5, 0.8, 1.0))
        return RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [window],
            objects: [dresser], capturedAt: AirflowTestRooms.date
        )
    }

    private func candidate(_ center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.30, height: Float = 0.20, grille: Double? = 0.6, sightings: Int = 10) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    private func build(_ candidates: [HVACCandidate], geometry: RoomGeometry?) -> HVACCandidateList {
        HVACCandidateListBuilder.build(
            candidates: candidates, context: geometry?.spatialContext ?? RoomSpatialContext(floorY: 0, ceilingY: 2.5),
            annotations: noAnnotations, geometry: geometry, locale: english
        )
    }

    func testACandidateOnTheDresserIsNotListedAndKeptWithItsReason() throws {
        let drawer = candidate(SIMD3(1.49, 0.5, 0.1), normal: SIMD3(-1, 0, 0), width: 0.39, height: 0.17)
        let fan = candidate(SIMD3(0, 2.47, 0), normal: SIMD3(0, -1, 0))
        let list = build([drawer, fan], geometry: try geometry())
        XCTAssertNil(list.row(for: drawer.id))
        XCTAssertNotNil(list.row(for: fan.id))
        XCTAssertEqual(list.setAside, [HVACSetAsideCandidate(candidate: drawer, reason: .onFurniture)])
    }

    func testACandidateOnTheWindowIsNotListed() throws {
        let blinds = candidate(SIMD3(0.1, 1.6, -1.46), normal: SIMD3(0, 0, 1), width: 0.97, height: 0.39)
        let list = build([blinds], geometry: try geometry())
        XCTAssertTrue(list.isEmpty)
        XCTAssertEqual(list.setAside.map(\.reason), [.onWindowOrDoor])
    }

    func testACandidateFortyCentimetersInFrontOfAWallIsNotListed() throws {
        let box = candidate(SIMD3(-0.5, 1.2, -1.1), normal: SIMD3(0, 0, 1))
        XCTAssertTrue(build([box], geometry: try geometry()).isEmpty)
    }

    func testARoomWithoutAModelKeepsTodaysBehavior() {
        let box = candidate(SIMD3(-0.5, 1.2, -1.1), normal: SIMD3(0, 0, 1))
        let list = build([box], geometry: nil)
        XCTAssertNotNil(list.row(for: box.id))
        XCTAssertTrue(list.setAside.isEmpty)
    }

    func testAKnobOfEightCentimetersIsNotListedButARegisterSevenCentimetersShortIs() throws {
        let knob = candidate(SIMD3(-1.9, 0.94, 0.2), normal: SIMD3(1, 0, 0), width: 0.08, height: 0.06)
        let register = candidate(SIMD3(0.5, 0.07, -1.35), normal: SIMD3(0, 0.62, 0.78), width: 0.31, height: 0.07, grille: 0.46, sightings: 50)
        let list = build([knob, register], geometry: try geometry())
        XCTAssertNil(list.row(for: knob.id))
        XCTAssertEqual(list.setAside.first { $0.candidate.id == knob.id }?.reason, .tooSmall)
        XCTAssertNotNil(list.row(for: register.id))
    }

    /// A cable or a crack is long but not a vent: under 0.05 m short it is too small.
    func testAStripUnderFiveCentimetersIsTooSmall() {
        let cable = candidate(SIMD3(0, 2.47, 0), normal: SIMD3(0, -1, 0), width: 0.40, height: 0.03)
        XCTAssertTrue(build([cable], geometry: nil).isEmpty)
    }

    /// The owner's floor registers read a normal y of 0.37 to 0.66: the register lies on the floor and is scored so.
    /// Task b115: when the slant is a plane fit through four corners, it is a slanted face low on the wall and keeps
    /// its facing, and it is scored and named exactly as before. A center hit gets the floor's facing, as before.
    func testAFloorRegisterSeenAtASlantIsListedOnTheFloorWithoutTheFloorPenalty() throws {
        let slant = simd_normalize(SIMD3<Float>(0, 0.62, 0.78))
        var centerHit = candidate(SIMD3(0.5, 0.07, -1.35), normal: slant, width: 0.31, height: 0.07, grille: 0.46, sightings: 154)
        centerHit.boxSource = .detectorPlane
        centerHit.seenByDetector = 154
        centerHit.centerHitSightings = 154
        var corners = candidate(SIMD3(0.5, 0.07, -1.35), normal: slant, width: 0.31, height: 0.07, grille: 0.46, sightings: 154)
        // Fix round 2: every view read the same facing.
        corners.cornerNormal = CodableVector3(slant)
        corners.cornerSightings = 154
        corners.cornerAgreement = 1
        let floorRow = try XCTUnwrap(build([centerHit], geometry: try geometry()).likely.first)
        let slantRow = try XCTUnwrap(build([corners], geometry: try geometry()).likely.first)
        for row in [floorRow, slantRow] {
            XCTAssertEqual(row.contextText, "Floor")
            XCTAssertEqual(row.score.components["onFloor"], 0)
            XCTAssertNil(row.score.components["tooSmall"], "a register can be 0.07 m short")
        }
        XCTAssertEqual(floorRow.candidate.normal.simd, SIMD3(0, 1, 0))
        XCTAssertEqual(slantRow.candidate.normal.simd, slant, "the slant measured at its corners is kept")
    }

    func testTheSameFanSeenTwiceIsListedOnceAndTheOneSeenMoreOftenStays() throws {
        let fan = candidate(SIMD3(0.2, 2.46, 0.3), normal: SIMD3(0, -1, 0), width: 0.23, height: 0.14, sightings: 13)
        let again = candidate(SIMD3(0.25, 2.47, 0.35), normal: SIMD3(0, -1, 0), width: 0.33, height: 0.37, sightings: 4)
        let list = build([again, fan], geometry: try geometry())
        XCTAssertEqual((list.likely + list.lessLikely).map(\.id), [fan.id])
        XCTAssertEqual(list.setAside, [HVACSetAsideCandidate(candidate: again, reason: .sameAsAnother)])
    }

    func testTwoVentsOnDifferentSurfacesAreNotMerged() throws {
        // The foot of the wall at z -1.5 and the floor right in front of it.
        let wallReturn = candidate(SIMD3(-1.0, 0.2, -1.49), normal: SIMD3(0, 0, 1))
        let floorRegister = candidate(SIMD3(-1.0, 0.01, -1.35), normal: SIMD3(0, 1, 0), grille: 0.6)
        XCTAssertLessThan(simd_distance(wallReturn.center.simd, floorRegister.center.simd), HVACDetectionConstants.sameThingDistanceMeters)
        XCTAssertEqual(build([wallReturn, floorRegister], geometry: try geometry()).count, 2)
    }

    func testTheFirstListShowsAtMostSixAndTheRestIsLessLikely() throws {
        let vents = (0..<9).map { index in
            candidate(SIMD3(-1.6 + Float(index) * 0.4, 2.46, 0), normal: SIMD3(0, -1, 0), sightings: 10 + index)
        }
        let list = build(vents, geometry: try geometry())
        XCTAssertEqual(list.likely.count, HVACDetectionConstants.maximumLikelyCandidates)
        XCTAssertEqual(list.lessLikely.count, 3)
        XCTAssertEqual(list.count, 9)
        // Best first: the ones seen most often.
        XCTAssertEqual(list.likely.first?.id, vents.last?.id)
        XCTAssertEqual(Set(list.lessLikely.map(\.id)), Set(vents.prefix(3).map(\.id)))
    }

    func testACandidateSeenOneHundredTimesIsListedAboveOneSeenFiveTimes() throws {
        let seldom = candidate(SIMD3(-1.0, 2.2, -1.49), normal: SIMD3(0, 0, 1), sightings: 5)
        let often = candidate(SIMD3(1.0, 2.2, -1.49), normal: SIMD3(0, 0, 1), sightings: 100)
        let list = build([seldom, often], geometry: try geometry())
        XCTAssertEqual(list.likely.map(\.id), [often.id, seldom.id])
    }
}

/// Task 40: with long shapes admitted (aspect ratio 0.1), the edges of boards, baseboards, and door
/// frames come in. The rules take them out.
final class HVACCandidateLongShapeTests: XCTestCase {
    private func geometry() throws -> RoomGeometry {
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0), width: 0.8, height: 2.0, yaw: .pi / 2)
        return RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [door], capturedAt: AirflowTestRooms.date)
    }

    private func candidate(_ center: SIMD3<Float>, normal: SIMD3<Float>, width: Float, height: Float) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal), widthMeters: width, heightMeters: height,
            observationCount: 10, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.3,
            firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    func testABaseboardLongerThanOneAndAHalfMetersIsTooLarge() throws {
        let baseboard = candidate(SIMD3(0, 0.05, -1.49), normal: SIMD3(0, 0, 1), width: 2.2, height: 0.09)
        let selection = HVACCandidateSelection.select([baseboard], geometry: try geometry())
        XCTAssertEqual(selection.setAside.map(\.reason), [.tooLarge])
        // Also without a room model.
        XCTAssertEqual(HVACCandidateSelection.select([baseboard], geometry: nil).setAside.map(\.reason), [.tooLarge])
    }

    func testADoorFrameOnTheDoorIsOut() throws {
        let jamb = candidate(SIMD3(-1.98, 1.0, 0.36), normal: SIMD3(1, 0, 0), width: 0.06, height: 1.4)
        XCTAssertEqual(HVACCandidateSelection.select([jamb], geometry: try geometry()).setAside.map(\.reason), [.onWindowOrDoor])
    }

    /// The owner's register is 0.32 by 0.06 m, a ratio of 0.19: long, and a vent.
    func testALongRegisterIsKept() throws {
        let register = candidate(SIMD3(0.5, 0.01, -1.3), normal: SIMD3(0, 1, 0), width: 0.32, height: 0.06)
        XCTAssertEqual(HVACCandidateSelection.select([register], geometry: try geometry()).kept.map(\.id), [register.id])
    }
}
