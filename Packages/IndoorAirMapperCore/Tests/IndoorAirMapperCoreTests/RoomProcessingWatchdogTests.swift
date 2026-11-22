import XCTest
@testable import IndoorAirMapperCore

/// After Finish the room scanner works out the room. The watchdog gives up only when the scanner stops showing signs of
/// life, so a big room that takes long but keeps going is never thrown away (2026-11-22).
final class RoomProcessingWatchdogTests: XCTestCase {
    func testFinishStartsTheWatch() {
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .finishTapped, isWatching: false, isResolved: false), .start)
    }

    func testASecondFinishDoesNotBuyMoreTime() {
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .finishTapped, isWatching: true, isResolved: false), .keep)
    }

    func testEachSignOfLifeGivesAFreshWait() {
        for event in [RoomProcessingWatchdog.Event.captureEnded, .rawDataReady] {
            XCTAssertEqual(RoomProcessingWatchdog.action(for: event, isWatching: true, isResolved: false), .restart, "\(event)")
        }
    }

    func testAScanThatEndsOnItsOwnIsWatchedToo() {
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .captureEnded, isWatching: false, isResolved: false), .start)
        XCTAssertEqual(RoomProcessingWatchdog.action(for: .rawDataReady, isWatching: false, isResolved: false), .start)
    }

    func testNothingIsWatchedOnceTheScanHasItsAnswer() {
        for event in [RoomProcessingWatchdog.Event.finishTapped, .captureEnded, .rawDataReady] {
            for watching in [false, true] {
                XCTAssertEqual(RoomProcessingWatchdog.action(for: event, isWatching: watching, isResolved: true), .keep, "\(event) \(watching)")
            }
        }
    }

    func testTheWaitIsNinetySecondsEachTime() {
        XCTAssertEqual(RoomProcessingWatchdog.waitSeconds, 90)
    }
}
