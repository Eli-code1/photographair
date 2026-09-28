import XCTest
import simd
@testable import IndoorAirMapperCore

/// Spec §57 and §67: an estimate must never read as a measurement.
final class AirflowEstimateSafetyTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func sampleInputs() throws -> [AirflowInput] {
        let nearReturn = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(-1, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(1, 2.5, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        return [
            try AirflowTestRooms.classroomInput(),
            AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: nearReturn, includeStreamlines: true),
            AirflowInput(geometry: nil, hvac: try AirflowTestRooms.leftSupplyRightReturn(), includeStreamlines: true),
            AirflowInput(geometry: nil, hvac: [], includeStreamlines: true),
        ]
    }

    func testEstimateJSONContainsNoSpeedFlowOrAirChangeTerms() throws {
        var sawReachedSink = false
        for input in try sampleInputs() {
            let estimate = try estimator.estimate(input)
            sawReachedSink = sawReachedSink || estimate.streamlines.contains { $0.termination == .reachedSink }
            let json = String(decoding: try JSONCoding.encoder().encode(estimate), as: UTF8.self).lowercased()

            for term in ["velocity", "speed", "cfm", "m/s"] {
                XCTAssertFalse(json.contains(term), "estimate JSON contains \"\(term)\"")
            }
            // "ach" is matched as a standalone word: the fixed contract value "reachedSink" contains those letters
            // but is not an air change rate.
            XCTAssertNil(json.range(of: "(?<![a-z])ach(?![a-z])", options: .regularExpression), "estimate JSON contains \"ach\"")
            XCTAssertTrue(json.contains("\"estimated air movement\""))
        }
        XCTAssertTrue(sawReachedSink, "the samples should cover a streamline that reaches a sink")
    }

    func testEveryStreamlineIsBoundedAndFinelySampled() throws {
        for input in try sampleInputs() {
            for streamline in try estimator.estimate(input).streamlines {
                XCTAssertLessThanOrEqual(streamline.points.count, 151)
                for (a, b) in zip(streamline.points, streamline.points.dropFirst()) {
                    XCTAssertLessThanOrEqual(simd_distance(a.simd, b.simd), 0.11)
                }
            }
        }
    }

    func testClassroomRunsQuicklyAndGivesSeveralStreamlines() throws {
        let input = try AirflowTestRooms.classroomInput()
        // The time this thread was computing, not the time on the clock. The limit is on the
        // work of the estimate. Time on the clock also counts the wait for a free core, which
        // is seconds on a busy machine and says nothing about the estimate.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let estimate = try estimator.estimate(input)
        let computingSeconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000_000

        XCTAssertLessThan(computingSeconds, 1)
        XCTAssertGreaterThanOrEqual(estimate.streamlines.count, 3)
    }
}
