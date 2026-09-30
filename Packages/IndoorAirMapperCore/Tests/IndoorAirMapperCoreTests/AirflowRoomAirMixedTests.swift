import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 50, point 4: away from the fans the picture says plainly that it does not know which way the air goes,
/// and the direction arrows are drawn only where a fan reaches.
final class AirflowRoomAirMixedTests: XCTestCase {
    private func estimate(_ hvac: [HVACAnnotation], detail: AirflowDetail = .more) throws -> AirflowEstimate {
        try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true))
    }

    func testTheLineReadsPlainlyAndIsInformation() {
        XCTAssertEqual(ReviewAirflowText.roomAirMixedLegend, "Room air: mixed. The app does not know which way the air goes here.")
        XCTAssertEqual(AppMessage.reviewRoomAirMixed.kind, .information)
        XCTAssertEqual(AppMessage.reviewRoomAirMixed.place, .review)
        XCTAssertEqual(AppMessage.reviewRoomAirMixed.texts, [ReviewAirflowText.roomAirMixedLegend])
        XCTAssertFalse(ReviewAirflowText.roomAirMixedLegend.contains("\u{2014}"))
    }

    func testTheLineStandsOnceNearTheMiddleOfTheFreeFloor() throws {
        let result = try estimate(try AirflowTestRooms.leftSupplyRightReturn(), detail: .normal)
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

    func testNoVentsOrNoRoomGiveNoLine() throws {
        XCTAssertNil(try estimate([]).roomAirMixedLabelPosition)
        let noRoom = try QualitativeAirflowEstimator().estimate(AirflowInput(geometry: nil, hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true))
        XCTAssertNil(noRoom.roomAirMixedLabelPosition)
    }

    func testDirectionArrowsOnlyWhereAFanReaches() throws {
        // One small wall register in a corner: its fan reaches a short way, the rest of the room gets no arrows.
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
        XCTAssertFalse(arrows.contains { $0.origin.x > 0 }, "nothing in the far half of the room")
    }

    func testOldFilesWithoutTheLineStillDecode() throws {
        let json = #"{"label":"Estimated Air Movement","provenance":{"method":"qualitativePotentialField","estimated":true,"measured":false},"arrows":[],"streamlines":[],"generatedAt":"2026-09-27T10:00:00Z"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8)).roomAirMixedLabelPosition)
    }
}
