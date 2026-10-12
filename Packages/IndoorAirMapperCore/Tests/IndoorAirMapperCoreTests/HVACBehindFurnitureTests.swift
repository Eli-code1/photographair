import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 67 (review C, finding 2): the low wall return behind the owner's futon was seen 59 times
/// (C4308074) and set aside as onFurniture, because RoomPlan's sofa box reaches the wall. A
/// candidate on a wall (its normal within 20 degrees of horizontal) whose center is within 0.15 m
/// of a wall stays, even inside a furniture box. Made-up room with the futon case's numbers
/// (measured in the owner's room model, not his data): 4 m wide (x -2...2), 3 m long
/// (z -1.5...1.5), 2.5 m high; a sofa box 2.05 by 0.90 by 0.90 m standing on the floor whose back
/// reaches 0.0007 m past the wall at z -1.5; the return's center 0.002 m off that wall and 0.11 m
/// above the floor, inside the box, its normal 19.5 degrees above level and 2.7 degrees beside the
/// wall's normal, 0.31 by 0.10 m.
final class HVACBehindFurnitureTests: XCTestCase {
    private static let wallZ: Float = -1.5

    private func room(furniture: [RoomObject]? = nil) throws -> RoomGeometry {
        let sofa = try AirflowTestRooms.object("sofa", center: SIMD3(0.5, 0.449, Self.wallZ - 0.0007 + 0.4487), size: SIMD3(2.05, 0.899, 0.897))
        let dresser = try AirflowTestRooms.object("storage", center: SIMD3(1.75, 0.4, 0), size: SIMD3(0.5, 0.8, 1.0))
        return RoomGeometry(
            source: .fixture,
            surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5),
            objects: furniture ?? [sofa, dresser],
            capturedAt: AirflowTestRooms.date
        )
    }

    private func rules() throws -> HVACCandidateRoomRules {
        try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
    }

    /// A normal `degreesUp` above level, facing into the room from the wall at z -1.5, turned
    /// `degreesBeside` toward x.
    private func normal(degreesUp: Float, degreesBeside: Float = 0) -> SIMD3<Float> {
        let up = degreesUp * .pi / 180, beside = degreesBeside * .pi / 180
        return SIMD3(cos(up) * sin(beside), sin(up), cos(up) * cos(beside))
    }

    private func candidate(at center: SIMD3<Float>, normal: SIMD3<Float>, width: Float = 0.31, height: Float = 0.10, sightings: Int = 59) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(simd_normalize(normal)),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.12,
            meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.30, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    /// One candidate per test, so its id stays the same.
    private lazy var futonReturn = candidate(at: SIMD3(0.5, 0.11, Self.wallZ + 0.002), normal: normal(degreesUp: 19.5, degreesBeside: 2.7))

    func testTheNumbersAreTheControllers() {
        XCTAssertEqual(HVACDetectionConstants.behindFurnitureWallDistanceMeters, 0.15)
        XCTAssertEqual(HVACDetectionConstants.behindFurnitureMaximumDegreesFromLevel, 20)
    }

    func testTheFutonsReturnIsInsideTheSofaBoxAndStaysOnTheWall() throws {
        let rules = try rules()
        guard case .kept(let place) = rules.verdict(for: futonReturn), case .wall = place.surface else {
            return XCTFail("the return behind the futon stays on its wall")
        }
        XCTAssertTrue(place.isBehindFurniture)
        XCTAssertEqual(place.normal.z, 1, accuracy: 1e-4, "it takes the wall's normal, as at the foot of any wall")
    }

    func testWithoutTheSofaTheReturnIsNotBehindFurniture() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try room(furniture: [])))
        guard case .kept(let place) = rules.verdict(for: futonReturn) else { return XCTFail("kept") }
        XCTAssertFalse(place.isBehindFurniture)
    }

    func testTheNormalMustBeWithinTwentyDegreesOfLevel() throws {
        let rules = try rules()
        let at19 = candidate(at: SIMD3(0.5, 0.11, Self.wallZ + 0.002), normal: normal(degreesUp: 19.9))
        let at21 = candidate(at: SIMD3(0.5, 0.11, Self.wallZ + 0.002), normal: normal(degreesUp: 20.1))
        let down21 = candidate(at: SIMD3(0.5, 0.11, Self.wallZ + 0.002), normal: normal(degreesUp: -20.1))
        XCTAssertNotEqual(rules.verdict(for: at19), .setAside(.onFurniture))
        XCTAssertEqual(rules.verdict(for: at21), .setAside(.onFurniture))
        XCTAssertEqual(rules.verdict(for: down21), .setAside(.onFurniture))
    }

    /// The detector's boxes of the same return read a normal pointing up (corners on the floor):
    /// they stay out, as a cushion of the sofa does.
    func testAnUpFacingCandidateInTheBoxIsStillOnFurniture() throws {
        let rules = try rules()
        let detectorBox = candidate(at: SIMD3(0.4, 0.09, Self.wallZ + 0.03), normal: SIMD3(-0.07, 0.99, -0.11), width: 0.28, height: 0.68)
        let cushion = candidate(at: SIMD3(0.6, 0.45, Self.wallZ + 0.10), normal: SIMD3(0, 1, 0))
        XCTAssertEqual(rules.verdict(for: detectorBox), .setAside(.onFurniture))
        XCTAssertEqual(rules.verdict(for: cushion), .setAside(.onFurniture))
    }

    func testTheCenterMustBeWithinFifteenCentimetersOfAWall() throws {
        let rules = try rules()
        let near = candidate(at: SIMD3(0.5, 0.40, Self.wallZ + 0.149), normal: SIMD3(0, 0, 1))
        let far = candidate(at: SIMD3(0.5, 0.40, Self.wallZ + 0.151), normal: SIMD3(0, 0, 1))
        XCTAssertNotEqual(rules.verdict(for: near), .setAside(.onFurniture))
        XCTAssertEqual(rules.verdict(for: far), .setAside(.onFurniture), "the sofa's front or a drawer in it is still out")
    }

    func testTheDressersFrontIsStillOut() throws {
        let drawer = candidate(at: SIMD3(1.49, 0.5, 0.1), normal: SIMD3(-1, 0, 0))
        XCTAssertEqual(try rules().verdict(for: drawer), .setAside(.onFurniture))
    }

    func testTheSelectionAndTheListKeepTheReturnAndSayBehindFurniture() throws {
        let geometry = try room()
        let selection = HVACCandidateSelection.select([futonReturn], geometry: geometry)
        XCTAssertEqual(selection.kept.map(\.id), [futonReturn.id])
        XCTAssertEqual(selection.behindFurniture, [futonReturn.id])
        let list = HVACCandidateListBuilder.build(
            candidates: [futonReturn], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()),
            geometry: geometry, locale: Locale(identifier: "en_US")
        )
        let row = try XCTUnwrap(list.row(for: futonReturn.id))
        XCTAssertEqual(row.whyReasons.first, HVACCandidateWhy.behindFurniture)
        XCTAssertLessThanOrEqual(row.whyReasons.count, HVACCandidateWhy.maximumReasons)
    }

    func testAnotherRowDoesNotSayBehindFurniture() throws {
        let geometry = try room(furniture: [])
        let list = HVACCandidateListBuilder.build(
            candidates: [futonReturn], context: geometry.spatialContext, annotations: RoomAnnotations(roomID: UUID()),
            geometry: geometry, locale: Locale(identifier: "en_US")
        )
        let row = try XCTUnwrap(list.row(for: futonReturn.id))
        XCTAssertFalse(row.whyReasons.contains(HVACCandidateWhy.behindFurniture))
    }

    func testBehindFurnitureIsShortInformation() {
        XCTAssertEqual(HVACCandidateWhy.behindFurniture, "Behind furniture")
        XCTAssertTrue(HVACCandidateWhy.allReasons.contains(HVACCandidateWhy.behindFurniture))
        // Task 66: the reasons left the user's screens; the researchers read them in Settings, Diagnostics.
        XCTAssertTrue(AppMessage.settingsCandidateReasons.texts.contains(HVACCandidateWhy.behindFurniture))
        XCTAssertEqual(AppMessage.settingsCandidateReasons.kind, .information)
    }
}
