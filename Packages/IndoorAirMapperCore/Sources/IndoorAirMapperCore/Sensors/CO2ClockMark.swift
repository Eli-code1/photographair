import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Audit SENS-8: a reading's times come from the iPad's clock at three moments (the start, each reading heard in passing,
/// the log's download, whose times count back from that moment). A clock set by hand, or a large correction, between
/// them puts the sensor's minutes in the wrong place against the start, and nothing noticed.
///
/// The design, the simplest that is right: a reading keeps a mark of the iPad's steady clock beside its start. The
/// steady clock counts seconds since the iPad started, sleep included, and nobody can set it. At the stop and at each
/// log download the wall clock's time since the start is compared with the steady clock's; when they differ by more
/// than a minute (the sensor's interval) the clock was moved, the reading keeps how far (`clockMovedSeconds`), and the
/// air exchange is refused with its own reason, since its minutes can't be lined up. Nothing is shifted to repair it:
/// readings heard in passing before and after the move can't be told apart afterwards. A restart of the iPad starts the
/// steady clock again, so the check is skipped across one (the boot is part of the mark).
public struct CO2ClockMark: Codable, Equatable, Hashable, Sendable {
    /// The iPad's start this mark belongs to.
    public var boot: String
    /// Seconds on the steady clock, sleep included.
    public var seconds: Double

    public init(boot: String, seconds: Double) {
        self.boot = boot
        self.seconds = seconds
    }

    /// The steady clock now, nil when the system doesn't say (then nothing is checked).
    public static func current() -> CO2ClockMark? {
        #if canImport(Darwin)
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let boot = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        // CLOCK_MONOTONIC on Apple's systems goes on while the iPad sleeps (CLOCK_UPTIME_RAW stops).
        let nanoseconds = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        guard !boot.isEmpty, nanoseconds > 0 else { return nil }
        return CO2ClockMark(boot: boot, seconds: Double(nanoseconds) / 1_000_000_000)
        #else
        return nil
        #endif
    }
}

public enum CO2ClockCheck {
    /// A move up to this many seconds can't put a reading in another minute's place (the readings are a minute apart,
    /// and the start is kept to the whole second).
    public static let allowedSeconds: TimeInterval = 60
}

extension CO2Session {
    /// The reading after a look at the clocks at `wall`, with the steady clock's `mark`. Only while its minutes can
    /// still come in (until its log is read), and only within one start of the iPad. The largest move stays: a clock
    /// put right again doesn't put back the minutes kept while it was wrong.
    public func notingClock(at wall: Date, mark: CO2ClockMark?) -> CO2Session {
        guard logReadAt == nil, let start = startClock, let mark, mark.boot == start.boot, mark.seconds >= start.seconds else { return self }
        let moved = wall.timeIntervalSince(startedAt) - (mark.seconds - start.seconds)
        guard abs(moved) > CO2ClockCheck.allowedSeconds, abs(moved) > abs(clockMovedSeconds ?? 0) else { return self }
        var noted = self
        noted.clockMovedSeconds = moved.rounded()
        return noted
    }

    /// The iPad's clock was moved while this reading's minutes were coming in.
    public var clockWasMoved: Bool { abs(clockMovedSeconds ?? 0) > CO2ClockCheck.allowedSeconds }
}
