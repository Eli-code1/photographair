import XCTest
@testable import IndoorAirMapperCore

/// A room whose name ends in a rescan number as large as a whole number can be (typed, or read from a damaged room
/// file) stopped the app on Scan as New Room: the next number went past the largest whole number. Such a name is now
/// taken as a plain name, so the new room gets " (rescan)" after it.
final class RescanNameHugeNumberTests: XCTestCase {
    func testTheLargestNumberDoesNotStopTheApp() {
        let name = "Lab (rescan \(Int.max))"
        XCTAssertEqual(ScanRules.rescanRoomName(for: name, existingNames: [name]), "\(name) (rescan)")
    }

    func testANumberPastTheLimitIsAPlainName() {
        let name = "Lab (rescan \(ScanRules.largestRescanNumber + 1))"
        XCTAssertEqual(ScanRules.rescanRoomName(for: name, existingNames: [name]), "\(name) (rescan)")
    }

    func testTheLimitItselfStillCounts() {
        let name = "Lab (rescan \(ScanRules.largestRescanNumber))"
        XCTAssertEqual(ScanRules.rescanRoomName(for: name, existingNames: [name]), "Lab (rescan \(ScanRules.largestRescanNumber + 1))")
    }
}
