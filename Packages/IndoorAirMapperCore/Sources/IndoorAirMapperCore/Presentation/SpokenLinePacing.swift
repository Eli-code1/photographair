import Foundation

/// Fix round 1 of task b89: a line that changes while the person aims is spoken to VoiceOver at most once a second,
/// and the newest line is the one spoken. The screen asks how long to wait before speaking a line, waits, and says
/// so when it spoke.
public struct SpokenLinePacing: Equatable, Sendable {
    public static let minimumSeconds: Double = 1

    private var lastSpoken: String?
    private var lastSpokenAt: Double?

    public init() {}

    /// Seconds to wait before speaking `line`, 0 for now; nil when there's nothing to say (no line, or the one
    /// spoken last).
    public func wait(before line: String?, at now: Double) -> Double? {
        guard let line, line != lastSpoken else { return nil }
        guard let lastSpokenAt else { return 0 }
        return max(0, lastSpokenAt + Self.minimumSeconds - now)
    }

    /// `line` was spoken at `now`; nil when the line went away, so the same line is new again.
    public mutating func spoke(_ line: String?, at now: Double) {
        lastSpoken = line
        if line != nil { lastSpokenAt = now }
    }
}
