import XCTest
@testable import IndoorAirMapperCore

/// Audit SCAN-10: the capture's elapsed time came from the wall clock, so a clock set back during a capture locked
/// Finish Room ("Keep scanning: 12 s" stayed) and a clock set forward skipped the minimum. The capture counts on the
/// iPad's uptime now, which no clock change moves.
final class ScanCaptureClockTests: XCTestCase {
    func testElapsedTimeComesFromUptime() {
        let clock = ScanCaptureClock(startedAtUptime: 1_000)
        XCTAssertEqual(clock.elapsedSeconds(atUptime: 1_013), 13)
        XCTAssertTrue(ScanRules.isFinishAllowed(elapsedSeconds: clock.elapsedSeconds(atUptime: 1_013)))
    }

    func testUptimeThatSeemsToGoBackGivesZeroNotANegativeTime() {
        let clock = ScanCaptureClock(startedAtUptime: 1_000)
        XCTAssertEqual(clock.elapsedSeconds(atUptime: 990), 0)
    }
}
