import XCTest
@testable import IndoorAirMapperCore

final class RoomCardFormatterTests: XCTestCase {
    func testScanStatusText() {
        XCTAssertEqual(RoomCardFormatter.scanStatus(.complete), "✓ Scan complete")
        XCTAssertEqual(RoomCardFormatter.scanStatus(.notScanned), "Not scanned yet")
    }

    func testSamplerCountPlurals() {
        XCTAssertEqual(RoomCardFormatter.samplerCount(0), "0 samplers")
        XCTAssertEqual(RoomCardFormatter.samplerCount(1), "1 sampler")
        XCTAssertEqual(RoomCardFormatter.samplerCount(2), "2 samplers")
    }

    func testHVACCountPlurals() {
        XCTAssertEqual(RoomCardFormatter.hvacCount(0), "0 HVAC features")
        XCTAssertEqual(RoomCardFormatter.hvacCount(1), "1 HVAC feature")
        XCTAssertEqual(RoomCardFormatter.hvacCount(2), "2 HVAC features")
    }
}
