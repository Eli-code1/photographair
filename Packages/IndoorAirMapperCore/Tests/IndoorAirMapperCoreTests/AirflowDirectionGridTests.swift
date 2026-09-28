import XCTest
import simd
@testable import IndoorAirMapperCore

/// At More detail a coarse layer of short arrows at the middle of the room's height shows only the
/// direction of the estimated movement: same length, no arrow where the field is stagnant.
final class AirflowDirectionGridTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func estimate(_ geometry: RoomGeometry?, _ hvac: [HVACAnnotation], detail: AirflowDetail = .more) throws -> AirflowEstimate {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true))
    }

    func testMoreGivesUnitArrowsAtMidHeightInsideTheRoomAndOutsideFurniture() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 1.5, 0), size: SIMD3(1.6, 3.0, 1.6))
        let room = try AirflowTestRooms.standardRoom(objects: [cabinet])
        let arrows = try XCTUnwrap(try estimate(room, try AirflowTestRooms.leftSupplyRightReturn()).gridArrows)
        let space = try XCTUnwrap(AirflowSpace(geometry: room))

        XCTAssertGreaterThan(arrows.count, 20)
        for arrow in arrows {
            XCTAssertEqual(simd_length(arrow.direction.simd), 1, accuracy: 1e-5)
            XCTAssertEqual(arrow.origin.y, 1.5, accuracy: 1e-5)
            let tip = arrow.origin.simd + arrow.direction.simd * AirflowConstants.directionArrowLengthMeters
            for point in [arrow.origin.simd, tip] {
                XCTAssertTrue(space.isUsable(point), "\(point) is outside the room or inside furniture")
                XCTAssertFalse(abs(point.x) <= 0.8 && abs(point.z) <= 0.8, "\(point) is inside the cabinet")
            }
        }
    }

    func testArrowsFollowTheFieldDirection() throws {
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: try AirflowTestRooms.leftSupplyRightReturn(), settings: AirflowSettings(detail: .more), includeStreamlines: true)
        let arrows = try XCTUnwrap(try estimator.estimate(input).gridArrows)
        for arrow in arrows {
            let field = try XCTUnwrap(estimator.fieldDirection(at: arrow.origin.simd, input: input))
            XCTAssertEqual(simd_distance(field, arrow.direction.simd), 0, accuracy: 1e-5)
        }
    }

    func testNoArrowWhereTheFieldIsStagnant() throws {
        // With no vents there is no influence anywhere, so every cell is stagnant.
        XCTAssertEqual(try estimate(try AirflowTestRooms.standardRoom(), []).gridArrows, [])
    }

    func testOnlyMoreWithGeometryHasGridArrows() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        XCTAssertNil(try estimate(try AirflowTestRooms.standardRoom(), vents, detail: .less).gridArrows)
        XCTAssertNil(try estimate(try AirflowTestRooms.standardRoom(), vents, detail: .normal).gridArrows)
        XCTAssertNil(try estimate(nil, vents).gridArrows)
    }

    func testSameInputGivesTheSameArrows() throws {
        var input = try AirflowTestRooms.classroomInput()
        input.settings.detail = .more
        XCTAssertEqual(try estimator.estimate(input).gridArrows, try estimator.estimate(input).gridArrows)
    }

    func testEstimateWithoutGridArrowsStillDecodes() throws {
        let json = #"{"label": "Estimated Air Movement", "provenance": {"method": "qualitativePotentialField", "estimated": true, "measured": false}, "arrows": [], "streamlines": [], "generatedAt": "2026-09-27T12:00:00Z"}"#
        let decoded = try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8))
        XCTAssertNil(decoded.gridArrows)
    }

    func testEightVentRoomAtMoreStaysQuickAndBounded() throws {
        let input = try Self.eightVentInput()
        let clock = ContinuousClock()
        var result: AirflowEstimate?
        let elapsed = try clock.measure { result = try estimator.estimate(input) }
        // A guard against runaway cost, not a benchmark: this is a debug build on a machine shared with other
        // builds, where the same estimate has taken from under one second to about three.
        XCTAssertLessThan(elapsed, .seconds(6))
        let estimate = try XCTUnwrap(result)
        XCTAssertLessThanOrEqual(estimate.streamlines.count, AirflowConstants.maximumPathwaysPerRoom)
        XCTAssertFalse(try XCTUnwrap(estimate.gridArrows).isEmpty)
    }

    /// A 10 x 8 x 3 m room with five ceiling supplies of every pattern, two returns, and an exhaust.
    static func eightVentInput() throws -> AirflowInput {
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 10, length: 8, height: 3), objects: [
            try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(2, 0.75, 1)),
        ], capturedAt: AirflowTestRooms.date)
        let hvac = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, -2), pattern: .fourWay),
            try AirflowTestRooms.vent(.supply, at: SIMD3(3, 3, -2), pattern: .fourWay),
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 3, 2), pattern: .downward),
            try AirflowTestRooms.vent(.supply, at: SIMD3(-4.9, 2.5, 0), pattern: .linear, direction: SIMD3(1, -0.2, 0), surfaceNormal: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.supply, at: SIMD3(3, 3, 2), pattern: .unknown),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(4.9, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 3, 3), surfaceNormal: SIMD3(0, -1, 0)),
            try AirflowTestRooms.vent(.exhaust, at: SIMD3(0, 2.5, -3.9), surfaceNormal: SIMD3(0, 0, 1)),
        ]
        return AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: .more), includeStreamlines: true)
    }
}
