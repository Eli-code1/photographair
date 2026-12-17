import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 68, point 2: "A return or exhaust is close to this supply" counts the straight distance, height
/// included. Close means within 1.5 m. In room F the return is 2.15 m above the floor register and 1.38 m from it
/// seen from above, so it is not close.
final class AirflowShortWayTests: XCTestCase {
    private func notes(_ hvac: [HVACAnnotation]) throws -> [AirflowVentNoteKind] {
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: hvac, includeStreamlines: true)
        return (try QualitativeAirflowEstimator().estimate(input).ventNotes ?? []).map(\.kind)
    }

    private func supply() throws -> HVACAnnotation {
        try AirflowTestRooms.vent(.supply, at: SIMD3(0, 0.1, -2.9), pattern: .linear, surfaceNormal: SIMD3(0, 1, 0))
    }

    func testAReturnHighAboveASupplyIsNotClose() throws {
        let high = try AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 2.25, -1.9), surfaceNormal: SIMD3(0, 0, 1))
        XCTAssertFalse(try notes([try supply(), high]).contains(.shortWayToOutlet), "2.15 m above and 1.0 m away")
    }

    func testAReturnAtTheSameHeightOneMeterAwayIsClose() throws {
        let near = try AirflowTestRooms.vent(.returnAir, at: SIMD3(0, 0.1, -1.9), surfaceNormal: SIMD3(0, 1, 0))
        XCTAssertTrue(try notes([try supply(), near]).contains(.shortWayToOutlet))
    }

    func testCloseMeansWithinOneAndAHalfMetersStraight() throws {
        // 1.2 m along the floor and 0.8 m up: 1.44 m straight, close. 1.2 m and 1.0 m up: 1.56 m, not close.
        let inside = try AirflowTestRooms.vent(.returnAir, at: SIMD3(1.2, 0.9, -2.9), surfaceNormal: SIMD3(0, 0, 1))
        XCTAssertTrue(try notes([try supply(), inside]).contains(.shortWayToOutlet))
        let outside = try AirflowTestRooms.vent(.returnAir, at: SIMD3(1.2, 1.1, -2.9), surfaceNormal: SIMD3(0, 0, 1))
        XCTAssertFalse(try notes([try supply(), outside]).contains(.shortWayToOutlet))
    }

    func testMomHasNoShortWayNote() throws {
        let estimate = try QualitativeAirflowEstimator().estimate(try AirflowMomRoom.input())
        XCTAssertFalse((estimate.ventNotes ?? []).contains { $0.kind == .shortWayToOutlet }, "\(estimate.ventNotes ?? [])")
    }
}
