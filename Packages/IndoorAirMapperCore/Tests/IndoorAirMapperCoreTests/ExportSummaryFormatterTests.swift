import XCTest
@testable import IndoorAirMapperCore

final class ExportSummaryFormatterTests: XCTestCase {
    // MARK: counts

    func testAllCountsSingularAtOne() {
        XCTAssertEqual(
            ExportSummaryFormatter.counts(roomCount: 1, samplerCount: 1, hvacCount: 1, photoCount: 1),
            "1 room, 1 sampler, 1 HVAC feature, 1 photo"
        )
    }

    func testMixedCountsPluralizeIndependently() {
        XCTAssertEqual(
            ExportSummaryFormatter.counts(roomCount: 1, samplerCount: 2, hvacCount: 3, photoCount: 4),
            "1 room, 2 samplers, 3 HVAC features, 4 photos"
        )
    }

    func testZeroCountsArePlural() {
        XCTAssertEqual(
            ExportSummaryFormatter.counts(roomCount: 0, samplerCount: 0, hvacCount: 0, photoCount: 0),
            "0 rooms, 0 samplers, 0 HVAC features, 0 photos"
        )
    }

    // MARK: fileSize

    func testZeroBytes() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(0), "0 bytes")
    }

    func testSingleByteIsSingular() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(1), "1 byte")
    }

    func testPlainBytesBelowOneKilobyte() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(512), "512 bytes")
    }

    func testKilobytes() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(12_300), "12.3 KB")
    }

    func testMegabytes() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(2_400_000), "2.4 MB")
    }

    func testGigabytes() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(3_200_000_000), "3.2 GB")
    }

    /// The formatter never reads `Locale.current`, so a comma-decimal region can never turn
    /// "2.4 MB" into "2,4 MB" (numbers always use "." regardless of device locale).
    func testRoundsToOneDecimalPlace() {
        XCTAssertEqual(ExportSummaryFormatter.fileSize(2_449_000), "2.4 MB")
        XCTAssertEqual(ExportSummaryFormatter.fileSize(2_451_000), "2.5 MB")
    }
}
