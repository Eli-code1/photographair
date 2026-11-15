import Foundation

/// What the app went through since it was launched, for the flight recorder. Its lines are
/// for diagnostics, never shown to the user.
///
/// Why: on the owner's iPad on 2026-09-29 the camera picture of the annotation screen was black
/// on every scan after the iPad had slept between two rooms, until the app was started again.
/// The recording could not show it: the life of the app was recorded only while a room was
/// active. The uptime of the system does not count while the iPad sleeps and the clock does,
/// so a gap between the two says that it slept (2197 s of uptime in 2 h 14 min on the clock).
///
/// Task b98 (App Store review N10): the recording goes to the lab, and the uptime itself would tell when the iPad was
/// switched on, so no line holds it. A moment is written as the seconds since this launch, and only the gaps between
/// two moments (differences, which Apple's reason 35F9.1 for reading the uptime allows) are written as uptime.
public struct AppLifeRecord: Sendable {
    /// A clock that differs from the uptime by more than this says that the iPad slept.
    /// Both are read at different moments, so a few seconds of difference say nothing.
    public static let sleptAfterSeconds: TimeInterval = 60

    public struct Moment: Equatable, Sendable {
        /// `ProcessInfo.processInfo.systemUptime`: stops while the iPad sleeps.
        public var uptime: TimeInterval
        public var clock: Date

        public init(uptime: TimeInterval, clock: Date) {
            self.uptime = uptime
            self.clock = clock
        }
    }

    public enum Event: String, Sendable, CaseIterable {
        case active
        case inactive
        case background
        case foreground
        case memoryWarning
        case sessionInterrupted
        case sessionInterruptionEnded
        case sessionFailed
    }

    /// How much time passed between two moments, by the uptime and by the clock.
    public struct Gap: Equatable, Sendable {
        public var uptimeSeconds: TimeInterval
        public var clockSeconds: TimeInterval

        public init(from start: Moment, to end: Moment) {
            uptimeSeconds = end.uptime - start.uptime
            clockSeconds = end.clock.timeIntervalSince(start.clock)
        }

        public var slept: Bool {
            clockSeconds - uptimeSeconds > AppLifeRecord.sleptAfterSeconds
        }

        public var description: String {
            String(format: "uptime=%.1fs clock=%.1fs", uptimeSeconds, clockSeconds) + " slept=\(slept)"
        }
    }

    public let launch: Moment
    public private(set) var lastRoomEnd: Moment?
    private var counts: [Event: Int] = [:]
    private var lastEvent: (event: Event, at: Moment)?
    public private(set) var thermalState = "nominal"

    public init(launch: Moment) {
        self.launch = launch
    }

    public func count(of event: Event) -> Int {
        counts[event, default: 0]
    }

    /// Notes `event` and returns its line for the recording. The line says how much time
    /// passed since the event before it, and whether the iPad slept in between.
    public mutating func note(_ event: Event, at moment: Moment, detail: String? = nil) -> String {
        var line = "app \(event.rawValue) " + describe(moment)
        if let lastEvent {
            line += " since \(lastEvent.event.rawValue): " + Gap(from: lastEvent.at, to: moment).description
        }
        if let detail {
            line += " " + detail
        }
        counts[event, default: 0] += 1
        lastEvent = (event, moment)
        return line
    }

    /// Returns the line for the recording, or nil when the state did not change.
    public mutating func noteThermalState(_ state: String, at moment: Moment) -> String? {
        guard state != thermalState else { return nil }
        let line = "thermal state \(thermalState) to \(state) " + describe(moment)
        thermalState = state
        return line
    }

    public mutating func roomEnded(at moment: Moment) {
        lastRoomEnd = moment
    }

    /// For the start of a scan: the time since the last end of a room, or since the launch
    /// for the first scan.
    public func scanStartLine(at now: Moment) -> String {
        "scan starts " + describe(now) + " " + sinceLastRoom(at: now)
    }

    /// Everything that is known about what came before, for the line of a black picture.
    public func facts(at now: Moment) -> String {
        let counted = Event.allCases.map { "\($0.rawValue)=\(count(of: $0))" }.joined(separator: " ")
        let last = lastEvent.map { "last event: \($0.event.rawValue) " + Gap(from: $0.at, to: now).description + " ago" }
            ?? "last event: none"
        return sinceLastRoom(at: now) + "; since the launch: \(counted) thermal=\(thermalState); " + last
    }

    private func sinceLastRoom(at now: Moment) -> String {
        if let lastRoomEnd {
            return "since the last end of a room: " + Gap(from: lastRoomEnd, to: now).description
        }
        return "since the launch: " + Gap(from: launch, to: now).description
    }

    /// The seconds since this launch and the clock time; never the uptime itself.
    private func describe(_ moment: Moment) -> String {
        String(format: "sinceLaunch=%.1fs", moment.uptime - launch.uptime) + " clock=" + moment.clock.formatted(.iso8601)
    }
}
