import Foundation

/// Audit SCAN-10: the time a capture has run, counted on the iPad's uptime (`ProcessInfo.systemUptime`), which no
/// change of the clock moves. On the wall clock a clock set back during a capture held back the hints that wait for
/// a time into the scan; set forward, it brought them too early. (Until task 109 the same time also locked Finish
/// Room for the first 12 seconds.)
public struct ScanCaptureClock: Equatable, Sendable {
    public let startedAtUptime: TimeInterval

    public init(startedAtUptime: TimeInterval) {
        self.startedAtUptime = startedAtUptime
    }

    public func elapsedSeconds(atUptime uptime: TimeInterval) -> TimeInterval {
        let elapsed = uptime - startedAtUptime
        return elapsed.isFinite ? max(elapsed, 0) : 0
    }
}
