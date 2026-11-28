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
        guard let lastSpokenAt else { return .speakNow }
        let wait = lastSpokenAt + Self.gapSeconds - now
        return wait > 0 ? .wait(seconds: wait) : .speakNow
    }

    public mutating func spoke(_ line: String, at now: Double) {
        spokenAt = spokenAt.filter { now - $0.value <= Self.repeatSeconds }
        spokenAt[line] = now
        lastSpokenAt = now
    }
}
