import XCTest
import simd
@testable import IndoorAirMapperCore

final class QualitativeAirflowEstimatorTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func arrows(for vents: [HVACAnnotation], geometry: RoomGeometry? = nil) throws -> [AirflowArrow] {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: vents, includeStreamlines: false)).arrows
    }

    private func assertUnit(_ vector: SIMD3<Float>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(simd_length(vector), 1, accuracy: 1e-5, file: file, line: line)
    }

    // MARK: Field (spec §61 to §63, §105)

    func testFieldAtRoomCenterPointsFromSupplyTowardReturn() throws {
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: false)
        let direction = try XCTUnwrap(estimator.fieldDirection(at: SIMD3(0, 1.5, 0), input: input))

        XCTAssertGreaterThan(direction.x, 0)
        XCTAssertGreaterThan(direction.x, abs(direction.y))
        XCTAssertGreaterThan(direction.x, abs(direction.z))
        assertUnit(direction)
    }

    func testFieldIsFiniteExactlyAtTheSinkAndAtTheSupply() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, includeStreamlines: false)

        for vent in vents {
            let direction = try XCTUnwrap(estimator.fieldDirection(at: vent.transform.position, input: input))
            XCTAssertTrue(direction.x.isFinite && direction.y.isFinite && direction.z.isFinite)
        }
    }

    func testFieldNearAReturnPointsIntoIt() throws {
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 3, 0))
        let input = AirflowInput(hvac: [returnVent], includeStreamlines: false)
        let direction = try XCTUnwrap(estimator.fieldDirection(at: SIMD3(0.2, 2.8, 0), input: input))
        XCTAssertGreaterThan(simd_dot(direction, simd_normalize(SIMD3(-0.2, 0.2, 0))), 0.99)
    }

    func testFieldIsNilOutsideTheRoomAndInsideObstacles() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 1, 2), size: SIMD3(1.2, 2.0, 0.6))
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(objects: [cabinet]), hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: false)
        XCTAssertNil(estimator.fieldDirection(at: SIMD3(6, 1.5, 0), input: input))
        XCTAssertNil(estimator.fieldDirection(at: SIMD3(0, 1, 2), input: input))
    }

    func testUnknownTypeHasNoInfluence() throws {
        let unknown = try AirflowTestRooms.vent(.unknown, at: SIMD3(0, 3, 0), pattern: .downward)
        XCTAssertNil(estimator.fieldDirection(at: SIMD3(0, 2, 0), input: AirflowInput(hvac: [unknown], includeStreamlines: false)))
    }

    // MARK: Arrows (spec §58)

    func testFourWaySupplyGivesFourTiltedUnitArrows() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        let result = try arrows(for: [vent])

        XCTAssertEqual(result.count, 4)
        // Along the ceiling: the same small tilt the pathway bundles use, in the field and the arrows alike.
        let tilt = AirflowConstants.ceilingThrowTiltDegrees * .pi / 180
        XCTAssertEqual(AirflowConstants.ceilingThrowTiltDegrees, 10)
        for arrow in result {
            assertUnit(arrow.direction.simd)
            XCTAssertLessThan(arrow.direction.y, 0)
            XCTAssertEqual(arrow.direction.y, -sin(tilt), accuracy: 1e-5)
            XCTAssertEqual(arrow.kind, .supplyDischarge)
            XCTAssertEqual(arrow.origin, vent.transform.position.codable)
        }
        // The four arrows spread in four different horizontal directions.
        let horizontal = result.map { simd_normalize(SIMD2($0.direction.x, $0.direction.z)) }
        for i in 0..<4 {
            for j in (i + 1)..<4 {
                XCTAssertLessThan(simd_dot(horizontal[i], horizontal[j]), 0.01)
            }
        }
    }

    func testDownwardSupplyGivesOneDownArrow() throws {
        let result = try arrows(for: [try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward, surfaceNormal: SIMD3(1, 0, 0))])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].direction, CodableVector3(x: 0, y: -1, z: 0))
    }

    func testUserDirectionOverridesPattern() throws {
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay, direction: SIMD3(0, 0, 2))
        let result = try arrows(for: [vent])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].direction, CodableVector3(x: 0, y: 0, z: 1))
    }

    func testZeroUserDirectionFallsBackToPattern() throws {
        // Not in a ceiling (no surface), so a downward pattern throws straight down (task 50).
        let vent = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward, direction: SIMD3(0, 0, 0), surfaceNormal: nil)
        XCTAssertEqual(try arrows(for: [vent]).map(\.direction), [CodableVector3(x: 0, y: -1, z: 0)])
    }

    func testLinearCustomAndUnknownPatternsUseSurfaceNormalThenDown() throws {
        for pattern in [DischargePattern.linear, .custom, .unknown] {
            let withNormal = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 2.5, 0), pattern: pattern, surfaceNormal: SIMD3(3, 0, 0))
            XCTAssertEqual(try arrows(for: [withNormal]).map(\.direction), [CodableVector3(x: 1, y: 0, z: 0)], "\(pattern)")
            let withoutNormal = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: pattern, surfaceNormal: nil)
            XCTAssertEqual(try arrows(for: [withoutNormal]).map(\.direction), [CodableVector3(x: 0, y: -1, z: 0)], "\(pattern)")
        }
    }

    func testReturnAndExhaustGiveShortArrowsPointingAtTheVent() throws {
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3, 3, 0))
        let exhaust = try AirflowTestRooms.vent(.exhaust, at: SIMD3(-4, 2.5, 1), surfaceNormal: SIMD3(1, 0, 0))

        for (vent, kind) in [(returnVent, AirflowArrowKind.returnIntake), (exhaust, .exhaustIntake)] {
            let result = try arrows(for: [vent])
            XCTAssertEqual(result.count, AirflowConstants.intakeArrowCount)
            for arrow in result {
                XCTAssertEqual(arrow.kind, kind)
                XCTAssertEqual(arrow.hvacID, vent.id)
                assertUnit(arrow.direction.simd)
                let toVent = vent.transform.position - arrow.origin.simd
                // One grille width out: the 0.6 m test vent.
                XCTAssertEqual(simd_length(toVent), AirflowVents.sinkReach(of: vent), accuracy: 1e-5)
                XCTAssertGreaterThan(simd_dot(arrow.direction.simd, simd_normalize(toVent)), 0.999)
            }
        }
    }

    func testUnknownTypeGivesNoArrows() throws {
        let unknown = try AirflowTestRooms.vent(.unknown, at: SIMD3(0, 3, 0), pattern: .fourWay)
        XCTAssertTrue(try arrows(for: [unknown]).isEmpty)
    }

    // MARK: Empty room (Review Focus 4)

    func testNoHVACGivesEmptyEstimate() throws {
        for geometry in [nil, try AirflowTestRooms.standardRoom()] {
            let estimate = try estimator.estimate(AirflowInput(geometry: geometry, hvac: [], includeStreamlines: true))
            XCTAssertTrue(estimate.arrows.isEmpty)
            XCTAssertTrue(estimate.streamlines.isEmpty)
            XCTAssertEqual(estimate.label, "Estimated Air Movement")
            XCTAssertTrue(estimate.provenance.estimated)
            XCTAssertFalse(estimate.provenance.measured)
        }
    }

    func testNilGeometryStillGivesArrowsButNoStreamlines() throws {
        let estimate = try estimator.estimate(AirflowInput(geometry: nil, hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
        XCTAssertEqual(estimate.arrows.count, 1 + AirflowConstants.intakeArrowCount)
        XCTAssertTrue(estimate.streamlines.isEmpty)
    }

    func testIncludeStreamlinesFalseGivesArrowsOnly() throws {
        let estimate = try estimator.estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: false))
        XCTAssertEqual(estimate.arrows.count, 1 + AirflowConstants.intakeArrowCount)
        XCTAssertTrue(estimate.streamlines.isEmpty)
    }
}

private extension SIMD3 where Scalar == Float {
    var codable: CodableVector3 { CodableVector3(self) }
}
