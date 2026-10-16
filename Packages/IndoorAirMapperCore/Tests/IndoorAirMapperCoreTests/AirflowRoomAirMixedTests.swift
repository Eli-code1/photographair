import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 50, point 4, kept by task 74: where no jet passes the picture says plainly that it does not know which
/// way the air goes, and the direction arrows are drawn only where a jet passes.
final class AirflowRoomAirMixedTests: XCTestCase {
    private func estimate(_ hvac: [HVACAnnotation], detail: AirflowDetail = .more) throws -> AirflowEstimate {
        try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true))
    }

    func testTheLineReadsPlainlyAndIsInformation() {
        XCTAssertEqual(ReviewAirflowText.roomAirMixedLegend, "Room air: mixed. Where no line passes, the app does not know which way the air goes.")
        XCTAssertEqual(AppMessage.reviewRoomAirMixed.kind, .information)
        XCTAssertEqual(AppMessage.reviewRoomAirMixed.place, .review)
        // Task 50, point 7: the full sentence in the legend, the short words on the picture. Both are information.
        XCTAssertEqual(ReviewAirflowText.roomAirMixedPictureLabel, "Room air: mixed")
        // Task 55 (review B, minor 10): the other rows of the legend of task 50 are in it too.
        XCTAssertEqual(AppMessage.reviewRoomAirMixed.texts, [
            ReviewAirflowText.roomAirMixedLegend, ReviewAirflowText.roomAirMixedPictureLabel,
            ReviewAirflowText.airStreamLegend, ReviewAirflowText.returnDrawLegend,
            // The owner's note (2026-10-15): an estimation, not CFD.
            ReviewAirflowText.estimateNotice,
        ])
        XCTAssertFalse(ReviewAirflowText.roomAirMixedLegend.contains("\u{2014}"))
    }

    /// A small wall register in a corner: its jet runs along the south wall, so the middle of the room is free.
    private func cornerRegister() throws -> HVACAnnotation {
        var register = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, -2.5), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0))
        register.widthMeters = 0.2
        register.heightMeters = 0.1
        return register
    }

    func testTheLineStandsOnceNearTheMiddleOfTheFreeFloor() throws {
        let result = try estimate([try cornerRegister()], detail: .normal)
        let position = try XCTUnwrap(result.roomAirMixedLabelPosition).simd
        let space = try XCTUnwrap(AirflowSpace(geometry: try AirflowTestRooms.standardRoom()))
        XCTAssertTrue(space.isInsideWalls(position))
        XCTAssertTrue(space.isUsable(position))
        // The standard room runs from -4 to 4 and -3 to 3: the middle is within one grid step of the origin.
        XCTAssertLessThan(simd_length(SIMD2(position.x, position.z)), AirflowConstants.directionGridSpacingMeters)
        XCTAssertEqual(position.y, AirflowConstants.roomAirMixedLabelHeightMeters, accuracy: 1e-4)
    }

    func testFurnitureInTheMiddleMovesTheLineToFreeFloor() throws {
        for (category, height) in [("sofa", Float(1.0)), ("table", 0.75)] {
            let piece = try AirflowTestRooms.object(category, center: SIMD3(0, height / 2, 0), size: SIMD3(2.4, height, 1.6))
            let geometry = try AirflowTestRooms.standardRoom(objects: [piece])
            let result = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: geometry, hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
            let position = try XCTUnwrap(result.roomAirMixedLabelPosition).simd
            XCTAssertFalse(abs(position.x) <= 1.2 && abs(position.z) <= 0.8, "\(category): not over it, seen from above")
        }
    }

    func testTheLabelStaysAwayFromEveryReturnFanAndTableTop() throws {
        // A table in the middle, a supply whose fan crosses toward it, and a large return near the middle.
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 1.0))
        let geometry = try AirflowTestRooms.standardRoom(objects: [table])
        var returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(1.2, 2.99, -1.0))
        returnVent.widthMeters = 1.26
        returnVent.heightMeters = 0.14
        let hvac = try AirflowTestRooms.leftSupplyRightReturn() + [returnVent]
        let result = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: geometry, hvac: hvac, includeStreamlines: true))
        let position = try XCTUnwrap(result.roomAirMixedLabelPosition).simd
        let seen = SIMD2(position.x, position.z)
        for ring in try XCTUnwrap(result.drawRings) {
            XCTAssertGreaterThan(simd_distance(seen, SIMD2(ring.center.x, ring.center.z)), ring.radiusMeters, "inside the ring of a return")
        }
        XCTAssertFalse(result.streamlines.isEmpty)
        for point in result.streamlines.flatMap(\.points) {
            XCTAssertGreaterThan(simd_distance(seen, SIMD2(point.x, point.z)), AirflowConstants.directionGridFanReachMeters, "within a fan's reach")
        }
        XCTAssertFalse(abs(position.x) <= 0.8 && abs(position.z) <= 0.5, "on the table top")
    }

    func testNoVentsOrNoRoomGiveNoLine() throws {
        XCTAssertNil(try estimate([]).roomAirMixedLabelPosition)
        let noRoom = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: nil, hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
        XCTAssertNil(noRoom.roomAirMixedLabelPosition)
    }

    func testDirectionArrowsOnlyWhereAFanReaches() throws {
        // One small wall register in a corner: its jet runs along the south wall, the rest of the room gets no arrows.
        var register = try AirflowTestRooms.vent(.supply, at: SIMD3(-3.99, 1.5, -2.5), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0))
        register.widthMeters = 0.2
        register.heightMeters = 0.1
        let result = try estimate([register])
        let arrows = try XCTUnwrap(result.gridArrows)
        XCTAssertFalse(arrows.isEmpty)
        let fanPoints = result.streamlines.flatMap(\.points).map { SIMD2($0.x, $0.z) }
        for arrow in arrows {
            let origin = SIMD2(arrow.origin.x, arrow.origin.z)
            let nearest = fanPoints.map { simd_distance($0, origin) }.min() ?? .infinity
            XCTAssertLessThanOrEqual(nearest, AirflowConstants.directionGridFanReachMeters + 1e-4)
        }
        XCTAssertFalse(arrows.contains { $0.origin.z > -1.5 }, "nothing away from the south wall the jet runs along")
    }

    func testOldFilesWithoutTheLineStillDecode() throws {
        let json = #"{"label":"Estimated Air Movement","provenance":{"method":"qualitativePotentialField","estimated":true,"measured":false},"arrows":[],"streamlines":[],"generatedAt":"2026-09-27T10:00:00Z"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8)).roomAirMixedLabelPosition)
    }
}
