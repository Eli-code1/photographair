import XCTest
@testable import IndoorAirMapperCore

/// Task 89: the sensor's logging interval. The bytes are the community client's
/// (`aranet4/client.py`, `Aranet4.set_readings_interval`, commit 414079c): 0x90, then the
/// interval in minutes, one byte each, written to the command characteristic with a response.
final class AranetIntervalTests: XCTestCase {
    func testTheCommandIsNinetyHexThenTheMinutes() {
        XCTAssertEqual(AranetInterval.commandByte, 0x90)
        XCTAssertEqual(AranetInterval.setCommand(minutes: 1), Data([0x90, 0x01]))
        XCTAssertEqual(AranetInterval.setCommand(minutes: 10), Data([0x90, 0x0A]))
        XCTAssertEqual(AranetInterval.setToOneMinute, Data([0x90, 0x01]))
    }

    func testOnlyTheSensorsOwnChoicesAreWritten() {
        XCTAssertEqual(AranetInterval.choicesMinutes, [1, 2, 5, 10])
        XCTAssertNil(AranetInterval.setCommand(minutes: 0))
        XCTAssertNil(AranetInterval.setCommand(minutes: 3))
        XCTAssertNil(AranetInterval.setCommand(minutes: 300))
    }

    /// The client checks its write by reading the interval again, in seconds, and comparing with minutes times 60.
    func testTheWriteIsConfirmedByReadingTheIntervalAgain() {
        XCTAssertTrue(AranetInterval.isConfirmed(minutes: 1, readSeconds: 60))
        XCTAssertFalse(AranetInterval.isConfirmed(minutes: 1, readSeconds: 300))
    }
}
