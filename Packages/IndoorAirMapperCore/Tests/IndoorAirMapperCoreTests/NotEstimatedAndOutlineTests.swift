import XCTest
import simd
@testable import IndoorAirMapperCore

/// Where the estimate has nothing to say it says so with a light mark on the floor, and nothing it draws across
/// the room lies outside the room's walls, whatever the room's shape or turn.
final class NotEstimatedAndOutlineTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()
    private static let date = AirflowTestRooms.date

    /// A full height wall from `a` to `b` on the floor, 3 m high. Which side it faces does not matter here.
    private func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) throws -> RoomSurface {
        let middle = (a + b) / 2
        let along = b - a
        let yaw = atan2(along.x, along.y) + .pi / 2
        return try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(middle.x, 1.5, middle.y), width: simd_length(along), height: 3, yaw: yaw)
    }

    private func floor(center: SIMD2<Float>, width: Float, length: Float, yaw: Float = 0) throws -> RoomSurface {
        var matrix = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)))
        matrix.columns.3 = SIMD4(center.x, 0, center.y, 1)
        return RoomSurface(kind: .floor, transform: try SpatialTransform(validating: matrix), dimensions: CodableVector3(x: width, y: length, z: 0))
    }

    /// An L: 8 x 6 m with the 4 x 3 m corner at +X, +Z cut away.
    private func lShapedRoom() throws -> RoomGeometry {
        let outline: [SIMD2<Float>] = [SIMD2(-4, -3), SIMD2(4, -3), SIMD2(4, 0), SIMD2(0, 0), SIMD2(0, 3), SIMD2(-4, 3)]
        var surfaces = try zip(outline, outline.dropFirst() + [outline[0]]).map { try wall($0, $1) }
        surfaces.append(try floor(center: .zero, width: 8, length: 6))
        return RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: Self.date)
    }

    private func isInsideL(_ point: CodableVector3) -> Bool {
        point.x >= -4 && point.x <= 4 && point.z >= -3 && point.z <= 3 && !(point.x > 0 && point.z > 0)
    }

    /// The standard 8 x 6 m box turned by 30 degrees about the vertical.
    private func turnedRoom() throws -> (RoomGeometry, simd_quatf) {
        let turn = simd_quatf(angle: .pi / 6, axis: SIMD3(0, 1, 0))
        let corners = [SIMD2<Float>(-4, -3), SIMD2(4, -3), SIMD2(4, 3), SIMD2(-4, 3)].map { corner -> SIMD2<Float> in
            let turned = turn.act(SIMD3(corner.x, 0, corner.y))
            return SIMD2(turned.x, turned.z)
        }
        var surfaces = try zip(corners, corners.dropFirst() + [corners[0]]).map { try wall($0, $1) }
        surfaces.append(try floor(center: .zero, width: 8, length: 6, yaw: .pi / 6))
        return (RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: Self.date), turn)
    }

    private func moreEstimate(_ geometry: RoomGeometry, _ hvac: [HVACAnnotation]) throws -> AirflowEstimate {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: .more), includeStreamlines: true))
    }

    // MARK: Inside the walls

    func testInsideTheWallsFollowsAnLShape() throws {
        let space = try XCTUnwrap(AirflowSpace(geometry: try lShapedRoom()))
        XCTAssertTrue(space.isInsideWalls(SIMD3(-2, 1.5, 2)))
        XCTAssertTrue(space.isInsideWalls(SIMD3(2, 1.5, -1.5)))
        XCTAssertFalse(space.isInsideWalls(SIMD3(2, 1.5, 1.5)), "the cut-away corner is outside")
        XCTAssertFalse(space.isInsideWalls(SIMD3(6, 1.5, 0)))
    }

    func testGridArrowsLieInsideAnLShapedRoom() throws {
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 2.5, 2), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1.5, -1.5), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        let arrows = try XCTUnwrap(try moreEstimate(try lShapedRoom(), vents).gridArrows)
        XCTAssertGreaterThan(arrows.count, 10)
        for arrow in arrows {
            let tip = arrow.origin.simd + arrow.direction.simd * AirflowConstants.directionArrowLengthMeters
            XCTAssertTrue(isInsideL(arrow.origin), "\(arrow.origin) is outside the room")
            XCTAssertTrue(isInsideL(CodableVector3(tip)), "the tip \(tip) is outside the room")
        }
    }

    func testGridArrowsLieInsideARoomTurnedByThirtyDegrees() throws {
        let (geometry, turn) = try turnedRoom()
        let vents = [
            try AirflowTestRooms.vent(.supply, at: turn.act(SIMD3(-3.9, 2.5, 0)), pattern: .linear, direction: turn.act(SIMD3(1, 0, 0)), surfaceNormal: turn.act(SIMD3(1, 0, 0))),
            try AirflowTestRooms.vent(.returnAir, at: turn.act(SIMD3(3.9, 1.5, 1)), surfaceNormal: turn.act(SIMD3(-1, 0, 0))),
        ]
        let arrows = try XCTUnwrap(try moreEstimate(geometry, vents).gridArrows)
        XCTAssertGreaterThan(arrows.count, 10)
        let back = turn.inverse
        for arrow in arrows {
            for point in [arrow.origin.simd, arrow.origin.simd + arrow.direction.simd * AirflowConstants.directionArrowLengthMeters] {
                let local = back.act(point)
                XCTAssertTrue(abs(local.x) <= 4.001 && abs(local.z) <= 3.001, "\(point) is outside the turned room")
            }
        }
    }

    // MARK: Not estimated here

    func testNoVentsMeansNothingIsEstimatedAnywhereInside() throws {
        let marks = try XCTUnwrap(try moreEstimate(try lShapedRoom(), []).notEstimatedMarks)
        XCTAssertGreaterThan(marks.count, 10)
        for mark in marks {
            XCTAssertTrue(isInsideL(mark), "\(mark) is outside the room")
            XCTAssertEqual(mark.y, AirflowConstants.notEstimatedMarkHeightMeters, accuracy: 1e-5, "on the floor")
        }
    }

    func testBehindALargeClosedBodyIsNotEstimated() throws {
        // A tall storage wall across most of the room, with the only supply on one side of it.
        let storage = try AirflowTestRooms.object("storage", center: SIMD3(0, 1.2, 0), size: SIMD3(0.5, 2.4, 5.0))
        let room = try AirflowTestRooms.standardRoom(objects: [storage])
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 1.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let marks = try XCTUnwrap(try moreEstimate(room, [supply]).notEstimatedMarks)
        XCTAssertTrue(marks.contains { $0.x > 1 && abs($0.z) < 1.5 }, "the space right behind the storage is marked")
        XCTAssertFalse(marks.contains { $0.x < -1 && abs($0.z) < 1.5 }, "in front of it the supply's air is estimated")
    }

    func testWhereTheEstimateSpeaksThereIsNoMark() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, settings: AirflowSettings(detail: .normal), includeStreamlines: true)
        let marks = try XCTUnwrap(try estimator.estimate(input).notEstimatedMarks)
        // In an open room with a supply, the field has a direction everywhere and nothing hides the supply.
        XCTAssertTrue(marks.isEmpty, "\(marks.count) marks in an open room")
    }

    func testMarksAreOptionalInAirflowJSONAndNeedGeometry() throws {
        XCTAssertNil(try estimator.estimate(AirflowInput(geometry: nil, hvac: [], includeStreamlines: true)).notEstimatedMarks)
        let json = #"{"label": "Estimated Air Movement", "provenance": {"method": "qualitativePotentialField", "estimated": true, "measured": false}, "arrows": [], "streamlines": [], "generatedAt": "2026-09-27T12:00:00Z"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8)).notEstimatedMarks)
    }

    func testLegendSaysWhatNoLineMeans() {
        XCTAssertEqual(ReviewAirflowText.notEstimatedLegend, "Not estimated here. Air may be still or mixed.")
        XCTAssertEqual(ReviewAirflowText.noLineLegend, "No line does not mean no air movement.")
    }
}
