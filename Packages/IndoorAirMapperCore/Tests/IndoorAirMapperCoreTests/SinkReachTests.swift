import XCTest
import simd
@testable import IndoorAirMapperCore

/// A return or exhaust pulls air only from close by: its pull fades over one grille width (the larger side of
/// the vent, at least 0.3 m). Air a few grille widths away is not visibly drawn toward it.
final class SinkReachTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func sized(_ vent: HVACAnnotation, _ width: Double?, _ height: Double?) -> HVACAnnotation {
        var copy = vent
        copy.widthMeters = width
        copy.heightMeters = height
        return copy
    }

    func testReachIsTheLargerSideAndAtLeastThirtyCentimeters() throws {
        let vent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 3, 0))
        XCTAssertEqual(AirflowVents.sinkReach(of: sized(vent, 0.84, 0.25)), 0.84, accuracy: 1e-6)
        XCTAssertEqual(AirflowVents.sinkReach(of: sized(vent, 0.2, 0.5)), 0.5, accuracy: 1e-6)
        XCTAssertEqual(AirflowVents.sinkReach(of: sized(vent, 0.2, 0.1)), AirflowConstants.minimumSinkReachMeters, accuracy: 1e-6)
        XCTAssertEqual(AirflowVents.sinkReach(of: sized(vent, nil, nil)), AirflowConstants.minimumSinkReachMeters, accuracy: 1e-6)
        // A side that is not a real length is left out; the other still counts.
        XCTAssertEqual(AirflowVents.sinkReach(of: sized(vent, .nan, 2)), 2, accuracy: 1e-6)
    }

    func testPullFadesOverOneGrilleWidth() {
        XCTAssertEqual(AirflowField.sinkDecay(distance: 0.6, reach: 0.6), 0.5, accuracy: 1e-6)
        XCTAssertLessThan(AirflowField.sinkDecay(distance: 1.2, reach: 0.6), 0.06)
        XCTAssertLessThan(AirflowField.sinkDecay(distance: 1.8, reach: 0.6), 0.013)
    }

    func testAirAFewGrilleWidthsAwayFollowsTheSupplyNotTheReturn() throws {
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(1, 1.5, 3), surfaceNormal: SIMD3(0, 0, -1)),
        ]
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, includeStreamlines: false)
        // 2 m in front of a 0.6 m return: the supply's throw decides.
        let direction = try XCTUnwrap(estimator.fieldDirection(at: SIMD3(1, 1.5, 1), input: input))
        XCTAssertGreaterThan(simd_dot(direction, SIMD3(1, 0, 0)), 0.95)
    }

    func testRightInFrontOfAReturnTheAirMovesIntoIt() throws {
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(1, 1.5, 3), surfaceNormal: SIMD3(0, 0, -1)),
        ]
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, includeStreamlines: false)
        let direction = try XCTUnwrap(estimator.fieldDirection(at: SIMD3(1, 1.5, 2.8), input: input))
        XCTAssertGreaterThan(simd_dot(direction, SIMD3(0, 0, 1)), 0.9)
    }

    func testReturnsAndExhaustsGetShortIntakeArrowsWithinOneGrilleWidth() throws {
        let returnVent = sized(try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.99, 2.4, -2), surfaceNormal: SIMD3(-1, 0, 0)), 0.84, 0.25)
        let exhaust = try AirflowTestRooms.vent(.exhaust, at: SIMD3(0, 3, 0))
        for (vent, kind) in [(returnVent, AirflowArrowKind.returnIntake), (exhaust, .exhaustIntake)] {
            let arrows = AirflowVents.arrows(for: vent)
            let reach = AirflowVents.sinkReach(of: vent)
            let position = vent.transform.position
            let normal = AirflowVents.intoRoomDirection(for: vent)
            XCTAssertEqual(arrows.count, AirflowConstants.intakeArrowCount)
            for arrow in arrows {
                XCTAssertEqual(arrow.kind, kind)
                XCTAssertEqual(arrow.hvacID, vent.id)
                let origin = arrow.origin.simd
                XCTAssertEqual(simd_distance(origin, position), reach, accuracy: 1e-4, "starts one grille width out")
                XCTAssertGreaterThan(simd_dot(origin - position, normal), 0, "on the room side")
                let length = try XCTUnwrap(arrow.lengthMeters)
                XCTAssertLessThan(length, reach)
                XCTAssertGreaterThan(simd_dot(arrow.direction.simd, simd_normalize(position - origin)), 0.9999, "points at the vent")
                XCTAssertEqual(simd_length(arrow.direction.simd), 1, accuracy: 1e-5)
            }
        }
    }

    func testNoPathwaysAreSeededAroundReturns() throws {
        var input = try AirflowTestRooms.classroomInput()
        input.settings.detail = .more
        let estimate = try estimator.estimate(input)
        XCTAssertFalse(estimate.streamlines.isEmpty)
        XCTAssertTrue(estimate.streamlines.allSatisfy { $0.kind == .supplyDischarge })
    }

    func testSupplyPathwaysStillEndAtTheReturn() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, settings: AirflowSettings(detail: .normal), includeStreamlines: true)
        XCTAssertTrue(try estimator.estimate(input).streamlines.contains { $0.termination == .reachedSink })
    }
}
