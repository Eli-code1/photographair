import XCTest
import simd
@testable import IndoorAirMapperCore

/// At More detail a coarse layer of short arrows at the middle of the room's height shows only the
/// direction of the estimated movement: same length, only beside a visible path.
final class AirflowDirectionGridTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func estimate(_ geometry: RoomGeometry?, _ hvac: [HVACAnnotation], detail: AirflowDetail = .more) throws -> AirflowEstimate {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true))
    }

    private func wallSupply() throws -> HVACAnnotation {
        try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, 0), pattern: .linear,
                                  direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
    }

    func testMoreGivesUnitArrowsAtMidHeightInsideTheRoomAndOutsideFurniture() throws {
        let cabinet = try AirflowTestRooms.object("storage", center: SIMD3(0, 1.5, 0), size: SIMD3(1.6, 3.0, 1.6))
        let room = try AirflowTestRooms.standardRoom(objects: [cabinet])
        let arrows = try XCTUnwrap(try estimate(room, [try wallSupply()]).gridArrows)
        let space = try XCTUnwrap(AirflowSpace(geometry: room))

        // Task 50: only where the one slot's fan reaches, so a handful instead of the whole room.
        XCTAssertGreaterThan(arrows.count, 3)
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

    func testArrowsFollowAnActualNearbySupplyPath() throws {
        let result = try estimate(try AirflowTestRooms.standardRoom(), [try wallSupply()])
        let arrows = try XCTUnwrap(result.gridArrows)
        XCTAssertFalse(arrows.isEmpty)
        for arrow in arrows {
            XCTAssertGreaterThan(arrow.direction.x, 0.9)
            XCTAssertTrue(result.streamlines.contains { line in
                zip(line.points, line.points.dropFirst()).contains { a, b in
                    let edge = b.simd - a.simd
                    let u = min(1, max(0, simd_dot(arrow.origin.simd - a.simd, edge) / simd_length_squared(edge)))
                    return simd_distance(arrow.origin.simd, a.simd + edge * u) <= AirflowConstants.directionGridFanReachMeters
                }
            })
        }
    }

    func testOnlyVisibleSegmentsAtTheRightHeightCanSupportAnArrow() throws {
        // A short partition leaves the origin inside the outer wall outline.
        let divider = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(0, 1.5, 0), width: 0.6, height: 3, yaw: .pi / 2)
        let room = try AirflowTestRooms.standardRoom(extraSurfaces: [divider])
        let space = try XCTUnwrap(AirflowSpace(geometry: room))
        let origin = SIMD3<Float>(-0.2, 1.5, 0)
        XCTAssertTrue(space.isInsideWalls(origin))
        XCTAssertNotEqual(space.trace(from: origin, to: SIMD3(0.1, 1.5, 0)), .clear)
        func line(_ x: Float, _ y: Float, reverse: Bool = false) -> AirflowStreamline {
            let z: Float = reverse ? -1 : 1
            return AirflowStreamline(sourceHVACID: UUID(), points: [CodableVector3(SIMD3(x,y,-z)), CodableVector3(SIMD3(x,y,z))],
                                     termination: .throwSpent, kind: .supplyDischarge)
        }
        func direction(_ lines: [AirflowStreamline]) -> SIMD3<Float>? {
            AirflowDirectionGrid.Paths(lines, height: origin.y).direction(at: origin, in: space)
        }
        let near = line(-0.2, 1.5)
        XCTAssertEqual(direction([near]), SIMD3<Float>(0,0,1), "between samples")
        XCTAssertNil(direction([line(-0.1, 2.916)]), "ceiling path above the same floor point")
        XCTAssertNil(direction([line(0.1, 1.5)]), "opposite side of a partition")
        XCTAssertNil(direction([near, line(-0.2, 1.5, reverse: true)]))
        var bad = near
        bad.points[1] = bad.points[0]
        XCTAssertNil(direction([bad]))
        bad.points[1].z = .nan
        XCTAssertNil(direction([bad]))
        var nonSupply = near
        nonSupply.kind = .returnIntake
        XCTAssertNil(direction([nonSupply]))
    }

    func testExplicitSystemOffCannotGenerateASketchEvenWithAnOldSupplyRole() throws {
        var vent = try wallSupply()
        vent.airAnswer = .systemOff
        let estimate = try estimate(try AirflowTestRooms.standardRoom(), [vent])
        XCTAssertTrue(estimate.arrows.isEmpty)
        XCTAssertTrue(estimate.streamlines.isEmpty)
        XCTAssertEqual(estimate.gridArrows, [])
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

    func testEightVentRoomAtMoreWorkStaysBounded() throws {
        let input = try Self.eightVentInput()
        let work = try AirflowTestRooms.work(of: input)
        XCTAssertGreaterThan(work.steps, 0)
        XCTAssertLessThanOrEqual(work.steps, work.stepLimit)
        XCTAssertLessThanOrEqual(work.samples, work.sampleLimit)
        let estimate = try estimator.estimate(input)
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
