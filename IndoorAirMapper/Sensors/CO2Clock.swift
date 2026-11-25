import Foundation
import IndoorAirMapperCore

/// Task 89: the time of the CO2 page. The real time, except in UI tests launched with
/// `-uiTestingCO2FastClock`, where a second is a minute from the launch on, so a session settles,
/// runs and stops in seconds and the package's rules (whole minutes) see a real looking series.
enum CO2Clock {
    static let fastLaunchArgument = "-uiTestingCO2FastClock"
    /// Seconds of the page per real second when fast.
    static let fastFactor: TimeInterval = 60

    private static let launch = Date()
    #if DEBUG
    private static let isFast = ProcessInfo.processInfo.arguments.contains(fastLaunchArgument)
    #else
    private static let isFast = false
    #endif

    static func now() -> Date {
        let real = Date()
        guard isFast else { return real }
        return launch.addingTimeInterval(real.timeIntervalSince(launch) * fastFactor)
    }

    /// Audit SENS-8: the iPad's steady clock, to notice a change of the wall clock during a reading. None with the fast
    /// clock of the UI tests, whose page time runs ahead of the steady clock on purpose.
    static func steadyMark() -> CO2ClockMark? {
        isFast ? nil : CO2ClockMark.current()
    }

    /// How long to wait for `seconds` of the page's time.
    static func realSeconds(_ seconds: TimeInterval) -> TimeInterval {
        isFast ? seconds / fastFactor : seconds
    }
}
