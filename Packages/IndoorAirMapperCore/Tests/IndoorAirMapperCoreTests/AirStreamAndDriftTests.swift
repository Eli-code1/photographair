import XCTest
import simd
@testable import IndoorAirMapperCore

/// A pathway from a supply is an "air stream" while it is inside the supply's throw, and "general drift"
/// after it: the likely way that air moves on toward a return or exhaust. The pathway's data says where
/// one ends and the other begins.
final class AirStreamAndDriftTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func lines(_ geometry: RoomGeometry, _ hvac: [HVACAnnotation], detail: AirflowDetail = .less) -> [AirflowStreamline] {
        StreamlineGenerator.streamlines(input: AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true), estimator: estimator)
    }

    func testThrowShareIsOneAtTheVentAndFallsAlongTheThrow() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0))
        let field = AirflowField(input: AirflowInput(hvac: [supply], includeStreamlines: true))
        XCTAssertEqual(field.throwShare(at: SIMD3(-2.99, 2.5, 0)), 1, accuracy: 0.01)
        XCTAssertGreaterThan(field.throwShare(at: SIMD3(-2, 2.5, 0)), field.throwShare(at: SIMD3(0, 2.5, 0)))
        // Behind the vent there is no throw at all.
        XCTAssertLessThan(field.throwShare(at: SIMD3(-3.5, 2.5, 0)), AirflowConstants.airStreamEndShare)
    }

    func testPathwayIsAirStreamInsideTheThrowThenDriftsToTheReturn() throws {
        let vents = try AirflowTestRooms.leftSupplyRightReturn()
        let streamline = try XCTUnwrap(lines(try AirflowTestRooms.standardRoom(), vents).first)
        XCTAssertEqual(streamline.termination, .reachedSink)
        let driftStart = try XCTUnwrap(streamline.driftStartIndex)
        XCTAssertGreaterThan(driftStart, 0)
        XCTAssertLessThan(driftStart, streamline.points.count - 1)

        let field = AirflowField(input: AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, includeStreamlines: true))
        for point in streamline.points[..<driftStart] {
            XCTAssertGreaterThanOrEqual(field.throwShare(at: point.simd), AirflowConstants.airStreamEndShare - 1e-4)
        }
        XCTAssertLessThan(field.throwShare(at: streamline.points[driftStart].simd), AirflowConstants.airStreamEndShare)
    }

    func testDriftTurnsTowardTheReturnWhenTheThrowPointsElsewhere() throws {
        let vents = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.5, -2.5), pattern: .linear, direction: SIMD3(0, 0, 1)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(-4, 1, -2), surfaceNormal: SIMD3(1, 0, 0)),
        ]
        let streamline = try XCTUnwrap(lines(try AirflowTestRooms.standardRoom(), vents).first)
        XCTAssertNotNil(streamline.driftStartIndex)
        XCTAssertEqual(streamline.termination, .reachedSink)
    }

    func testPathwayThatEndsInsideItsThrowHasNoDrift() throws {
        // One meter from the far wall, straight at it.
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(3, 1.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0), surfaceNormal: SIMD3(1, 0, 0))
        let streamline = try XCTUnwrap(lines(try AirflowTestRooms.standardRoom(), [supply]).first)
        XCTAssertEqual(streamline.termination, .hitWall)
        XCTAssertNil(streamline.driftStartIndex)
    }

    func testOldPathwayWithoutDriftStartDecodes() throws {
        let json = #"{"sourceHVACID": "7F9619FF-8B86-D011-B42D-00C04FC964FF", "points": [], "termination": "hitWall"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AirflowStreamline.self, from: Data(json.utf8)).driftStartIndex)
    }

    func testLegendNamesBothKindsOfLine() {
        XCTAssertEqual(ReviewAirflowText.airStreamLegend, "Air stream: air leaving a supply.")
        XCTAssertEqual(ReviewAirflowText.driftLegend, "General drift: where that air likely moves on, toward a return or exhaust.")
    }
}
