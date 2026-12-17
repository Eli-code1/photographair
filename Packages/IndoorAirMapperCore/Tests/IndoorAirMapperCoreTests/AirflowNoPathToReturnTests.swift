import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 50, point 1, kept by task 74: no line of a supply runs to a return or exhaust. The tester saw lines drop
/// from a ceiling supply and turn back up into a return 0.6 m away; air does not move like that, a return draws
/// only from about one grille width (the literature check).
final class AirflowNoPathToReturnTests: XCTestCase {
    /// Like room D of the owner's: a long ceiling supply and a long ceiling return 0.6 m apart.
    static func huddleLikeVents() throws -> [HVACAnnotation] {
        var supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.99, 0), pattern: .downward)
        supply.widthMeters = 1.1
        supply.heightMeters = 0.3
        var returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(0.6, 2.99, 0.3))
        returnVent.widthMeters = 1.26
        returnVent.heightMeters = 0.14
        return [supply, returnVent]
    }

    private func estimate(_ hvac: [HVACAnnotation], detail: AirflowDetail = .normal) throws -> AirflowEstimate {
        var settings = AirflowSettings()
        settings.detail = detail
        return try QualitativeAirflowEstimator().estimate(
            AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: hvac, settings: settings, includeStreamlines: true)
        )
    }

    private func assertNoLineEndsAtAReturn(_ hvac: [HVACAnnotation], file: StaticString = #filePath, line: UInt = #line) throws {
        for detail in AirflowDetail.allCases {
            let result = try estimate(hvac, detail: detail)
            XCTAssertFalse(result.streamlines.isEmpty, "\(detail)", file: file, line: line)
            for streamline in result.streamlines {
                XCTAssertNil(streamline.driftStartIndex, "no general drift is drawn", file: file, line: line)
                XCTAssertNotEqual(streamline.termination, .reachedSink, file: file, line: line)
                let end = try XCTUnwrap(streamline.points.last).simd
                for sink in hvac.filter(AirflowVents.isSink) {
                    let reach = AirflowVents.sinkReach(of: sink)
                    XCTAssertGreaterThan(simd_distance(end, sink.transform.position), reach, "\(detail): a line ends at \(sink.type)", file: file, line: line)
                }
            }
        }
    }

    func testNoLineEndsAtTheReturnNextToTheSupply() throws {
        try assertNoLineEndsAtAReturn(try Self.huddleLikeVents())
    }

    func testNoLineCrossesTheRoomIntoTheReturn() throws {
        try assertNoLineEndsAtAReturn(try AirflowTestRooms.leftSupplyRightReturn())
    }
}
