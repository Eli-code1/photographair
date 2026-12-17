import Foundation

/// Task 141: the warnings and status lines that show on the scan screen and the camera screens are spoken to VoiceOver,
/// calmly. A line is spoken when it shows, never again at each redraw; the same line not again for `repeatSeconds`, also
/// when it went away and came back (a hint comes and goes as the person walks); and two lines at least `gapSeconds`
/// apart, so one never cuts into the other. The screen asks what to do with the line it shows now, and says when it
/// spoke. `SpokenLinePacing` (once a second) stays for the aim lines that follow the iPad as it turns.
public struct StatusLineAnnouncing: Equatable, Sendable {
    public static let gapSeconds: Double = 3
    public static let repeatSeconds: Double = 30

    public enum Next: Equatable, Sendable {
        case speakNow
        /// Ask again after this many seconds, if the line still shows.
        case wait(seconds: Double)
        case stayQuiet
    }

    private var spokenAt: [String: Double] = [:]
    private var lastSpokenAt: Double?

    public init() {}

    /// How many lines are remembered: only those spoken within `repeatSeconds`.
    public var rememberedCount: Int { spokenAt.count }

    public func next(for line: String?, at now: Double) -> Next {
        guard let line, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .stayQuiet }
        if let at = spokenAt[line], now - at <= Self.repeatSeconds { return .stayQuiet }
        let wait = gapWait(at: now)
        return wait > 0 ? .wait(seconds: wait) : .speakNow
    }

    /// Review 1 of task 141, I3: another line of the same screen was spoken (the aim line, a side line, a save), so the
    /// gap counts from it too. It isn't remembered as a status line.
    public mutating func heard(at now: Double) {
        lastSpokenAt = max(lastSpokenAt ?? now, now)
    }

    /// Seconds until the gap after the last line spoken on the screen is over, 0 when it is.
    public func gapWait(at now: Double) -> Double {
        guard let lastSpokenAt else { return 0 }
        return max(0, lastSpokenAt + Self.gapSeconds - now)
    }

    /// Review 1 of task 141, m4: a line that asks the person to act (the iPad lost its place) or answers what they just did
    /// (a Place Here that found no top) went away, so it is new again the next time it shows.
    public mutating func went(_ line: String) {
        spokenAt[line] = nil
    }

    public mutating func spoke(_ line: String, at now: Double) {
        spokenAt = spokenAt.filter { now - $0.value <= Self.repeatSeconds }
        spokenAt[line] = now
        lastSpokenAt = now
    }
}
