import XCTest
import simd
@testable import IndoorAirMapperCore

/// A pathway from a supply is its jet only (task 50 and 74: no general drift is drawn on toward a return, since a
/// return draws only from about one grille width). Older files may still carry the index where their drift began.
final class AirStreamAndDriftTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func lines(_ geometry: RoomGeometry, _ hvac: [HVACAnnotation], detail: AirflowDetail = .less) -> [AirflowStreamline] {
        StreamlineGenerator.streamlines(input: AirflowInput(geometry: geometry, hvac: hvac, settings: AirflowSettings(detail: detail), includeStreamlines: true), estimator: estimator)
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
}
