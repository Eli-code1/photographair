import XCTest
import simd
@testable import IndoorAirMapperCore

/// At More detail, pathways are also traced into each return and exhaust from a ring around it,
/// so the picture shows where that air comes from. Pathways the field cannot deliver are dropped.
final class IntakePathwayTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func lines(_ geometry: RoomGeometry, _ hvac: [HVACAnnotation], detail: AirflowDetail = .more) -> [AirflowStreamline] {
        StreamlineGenerator.streamlines(input: AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true), estimator: estimator)
    }

    func testIntakeSeedsRingTheVentInsideTheRoomSide() throws {
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0))
        let seeds = AirflowPathwaySeeds.intakeSeeds(for: returnVent)
        XCTAssertEqual(seeds.count, AirflowPathwaySeeds.pathwayCount(for: returnVent))
        for seed in seeds {
            XCTAssertEqual(simd_distance(seed, returnVent.transform.position), AirflowConstants.intakeSeedRadiusMeters, accuracy: 1e-4)
            XCTAssertLessThan(seed.x, 3.9, "seeds lie on the room side of the vent")
        }
        XCTAssertTrue(AirflowPathwaySeeds.intakeSeeds(for: try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0))).isEmpty)
        XCTAssertTrue(AirflowPathwaySeeds.intakeSeeds(for: try AirflowTestRooms.vent(.unknown, at: SIMD3(0, 3, 0))).isEmpty)
    }

    func testPathwaysIntoAReturnEndAtTheReturn() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        let returnVent = vents[1]
        let intake = lines(try AirflowTestRooms.standardRoom(), vents).filter { $0.kind == .returnIntake }

        XCTAssertFalse(intake.isEmpty)
        for line in intake {
            XCTAssertEqual(line.sourceHVACID, returnVent.id)
            XCTAssertEqual(line.termination, .reachedSink)
            let last = try XCTUnwrap(line.points.last).simd
            XCTAssertLessThanOrEqual(simd_distance(last, returnVent.transform.position), AirflowConstants.sinkClampDistanceMeters + 1e-4)
        }
    }

    func testPathwaysIntoAnExhaustAreMarkedAsExhaust() throws {
        let exhaust = try AirflowTestRooms.vent(.exhaust, at: SIMD3(0, 2.9, 0), surfaceNormal: SIMD3(0, -1, 0))
        let intake = lines(try AirflowTestRooms.standardRoom(), [exhaust])
        XCTAssertFalse(intake.isEmpty)
        XCTAssertTrue(intake.allSatisfy { $0.kind == .exhaustIntake && $0.sourceHVACID == exhaust.id && $0.termination == .reachedSink })
    }

    func testPathwaysTheFieldCannotDeliverAreDropped() throws {
        // A full height partition 0.4 m in front of the return: every seed lies behind it.
        let partition = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(3.5, 1.5, 0), width: 6, height: 3, yaw: .pi / 2)
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0))
        let result = lines(try AirflowTestRooms.standardRoom(extraSurfaces: [partition]), [returnVent])
        XCTAssertTrue(result.isEmpty, "no pathway may be drawn into a return the air cannot reach")
    }

    func testOnlyMoreDetailTracesIntoReturns() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        for detail in [AirflowDetail.less, .normal] {
            let result = lines(try AirflowTestRooms.standardRoom(), vents, detail: detail)
            XCTAssertTrue(result.allSatisfy { $0.kind == .supplyDischarge }, "\(detail)")
        }
    }

    func testSupplyPathwaysAreMarkedAsSupply() throws {
        let result = lines(try AirflowTestRooms.standardRoom(), try AirflowTestRooms.leftSupplyRightReturn(), detail: .normal)
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.allSatisfy { $0.kind == .supplyDischarge })
    }

    func testOldStreamlinesWithoutAKindStillDecode() throws {
        let json = #"{"sourceHVACID": "7F9619FF-8B86-D011-B42D-00C04FC964FF", "points": [], "termination": "hitWall"}"#
        let streamline = try JSONCoding.decoder().decode(AirflowStreamline.self, from: Data(json.utf8))
        XCTAssertNil(streamline.kind)
    }
}
