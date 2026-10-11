import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 68, point 3: when fewer than a third of the grid's places can be estimated, the picture says one calm
/// line instead of covering the room with "Not estimated here" marks.
final class AirflowRoomNotEstimatedTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func estimate(_ geometry: RoomGeometry, _ hvac: [HVACAnnotation]) throws -> AirflowEstimate {
        try estimator.estimate(AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: .more), includeStreamlines: true))
    }

    private func westSupply() throws -> HVACAnnotation {
        try AirflowTestRooms.vent(.supply, at: SIMD3(-3.9, 1.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
    }

    func testASupplyWalledIntoAStripSaysOneLineAndNoMarks() throws {
        // A closed sliding partition across the room at x = -2.5 (a closed door surface, so the walls' outline
        // stays the room's): the supply's air reaches less than a fifth of the room.
        let wall = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2.5, 1.5, 0), width: 6, height: 3, yaw: .pi / 2, doorIsOpen: false)
        let result = try estimate(try AirflowTestRooms.standardRoom(extraSurfaces: [wall]), [try westSupply()])
        XCTAssertEqual(result.roomNotEstimated, true)
        XCTAssertEqual(result.notEstimatedMarks, [], "no field of marks")
    }

    func testAWallAcrossTheMiddleStillShowsItsMarks() throws {
        let result = try estimate(try AirflowTestRooms.standardRoom(extraSurfaces: [try AirflowTestRooms.partitionAtXZero()]), [try westSupply()])
        XCTAssertNil(result.roomNotEstimated, "half of the room is estimated")
        XCTAssertFalse(try XCTUnwrap(result.notEstimatedMarks).isEmpty)
    }

    func testAnOpenRoomAndMomNeedNoLine() throws {
        XCTAssertNil(try estimate(try AirflowTestRooms.standardRoom(), [try westSupply()]).roomNotEstimated)
        XCTAssertNil(try estimator.estimate(try AirflowMomRoom.input()).roomNotEstimated)
    }

    func testARoomWithoutVentsSaysTheLine() throws {
        let result = try estimate(try AirflowTestRooms.standardRoom(), [])
        XCTAssertEqual(result.roomNotEstimated, true)
        XCTAssertEqual(result.notEstimatedMarks, [])
    }

    func testTheLineIsCalmAndPlain() {
        XCTAssertEqual(ReviewAirflowText.roomNotEstimatedLine, "Air in this room could not be estimated from the vents placed.")
        XCTAssertEqual(AppMessage.reviewAirNotEstimated.kind, .shouldKnow)
        XCTAssertEqual(AppMessage.reviewAirNotEstimated.kind.look, .calmLine)
        XCTAssertEqual(AppMessage.reviewAirNotEstimated.place, .review)
        XCTAssertEqual(AppMessage.reviewAirNotEstimated.texts, [ReviewAirflowText.roomNotEstimatedLine])
        XCTAssertEqual(AirflowConstants.minimumEstimatedShare, 1.0 / 3, accuracy: 1e-6)
    }

    func testTheLineIsOptionalInAirflowJSON() throws {
        let json = #"{"label": "Estimated Air Movement", "provenance": {"method": "qualitativeFanAndDraw", "estimated": true, "measured": false}, "arrows": [], "streamlines": [], "generatedAt": "2026-09-27T12:00:00Z"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowEstimate.self, from: Data(json.utf8)).roomNotEstimated)
    }
}
