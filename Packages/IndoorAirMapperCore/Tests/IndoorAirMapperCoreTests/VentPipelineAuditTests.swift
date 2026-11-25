import XCTest
import simd
@testable import IndoorAirMapperCore

/// The vent pipeline items of the code audit of build 96 (docs/code-audit-2026-11-24/vent-pipeline.md), task 96.
final class VentPipelineAuditTests: XCTestCase {
    // MARK: PIPE-3

    func testAResultFromAPictureOlderThanASecondIsNotRaycast() {
        XCTAssertEqual(HVACDetectionConstants.maximumResultAgeSeconds, 1)
        XCTAssertFalse(HVACPipelinePolicy.isResultTooOld(frameUptime: 100, now: 100.4))
        XCTAssertTrue(HVACPipelinePolicy.isResultTooOld(frameUptime: 100, now: 101.2), "the model's first slow prediction")
        XCTAssertTrue(HVACPipelinePolicy.isResultTooOld(frameUptime: 100, now: .nan))
    }

    // MARK: PIPE-4

    func testOneFailedPictureNeverEndsTheVentSearchButThreeInARowDo() {
        var failures = HVACDetectionFailures()
        XCTAssertFalse(failures.failed(), "one picture lost")
        XCTAssertFalse(failures.failed())
        failures.succeeded()
        XCTAssertFalse(failures.failed(), "a good picture between starts the count again")
        XCTAssertFalse(failures.failed())
        XCTAssertTrue(failures.failed(), "three in a row: the search stops and says so")
        XCTAssertEqual(HVACDetectionFailures.maximumInARow, 3)
    }
}
