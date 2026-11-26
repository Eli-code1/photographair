import XCTest
@testable import IndoorAirMapperCore

/// Audit SCAN-10: the capture's elapsed time came from the wall clock, so a clock set back during a capture held back
/// what waits for a time into the scan, and a clock set forward brought it early. The capture counts on the iPad's
/// uptime now, which no clock change moves. (Task 109 took away the minimum time of Finish Room it was found with.)
final class ScanCaptureClockTests: XCTestCase {
    func testElapsedTimeComesFromUptime() {
        let clock = ScanCaptureClock(startedAtUptime: 1_000)
        XCTAssertEqual(clock.elapsedSeconds(atUptime: 1_013), 13)
        XCTAssertGreaterThanOrEqual(clock.elapsedSeconds(atUptime: 1_013), ScanLookUpReminder.earliestSeconds)
    }

    func testUptimeThatSeemsToGoBackGivesZeroNotANegativeTime() {
        let clock = ScanCaptureClock(startedAtUptime: 1_000)
        XCTAssertEqual(clock.elapsedSeconds(atUptime: 990), 0)
    }
}
