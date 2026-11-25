import XCTest
@testable import IndoorAirMapperCore

/// Audit CO2UI-3: the "disconnected" of a connection the app had just closed arrived after the next download had
/// connected, and failed that download.
final class AranetClosingConnectionsTests: XCTestCase {
    func testTheDisconnectOfAConnectionTheAppClosedIsLetGo() {
        var closing = AranetClosingConnections()
        closing.closed("A")
        XCTAssertFalse(closing.callbackEndsTheDownload(from: "A", downloading: "A"), "the old connection's goodbye")
        XCTAssertTrue(closing.callbackEndsTheDownload(from: "A", downloading: "A"), "a second one is the new connection's")
    }

    func testAnotherSensorsDisconnectNeverEndsTheDownload() {
        var closing = AranetClosingConnections()
        XCTAssertFalse(closing.callbackEndsTheDownload(from: "A", downloading: "B"))
        XCTAssertFalse(closing.callbackEndsTheDownload(from: "A", downloading: nil))
    }

    func testTwoClosedConnectionsAreLetGoTwice() {
        var closing = AranetClosingConnections()
        closing.closed("A")
        closing.closed("A")
        XCTAssertFalse(closing.callbackEndsTheDownload(from: "A", downloading: "A"))
        XCTAssertFalse(closing.callbackEndsTheDownload(from: "A", downloading: "A"))
        XCTAssertTrue(closing.callbackEndsTheDownload(from: "A", downloading: "A"))
    }
}
