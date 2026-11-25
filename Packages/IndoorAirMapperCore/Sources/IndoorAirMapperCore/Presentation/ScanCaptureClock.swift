import Foundation

/// Audit SCAN-10: the time a capture has run, counted on the iPad's uptime (`ProcessInfo.systemUptime`), which no
/// change of the clock moves. On the wall clock a clock set back during a capture kept "Keep scanning: 12 s" on the
/// screen and Finish Room locked; set forward, it skipped the minimum.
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
