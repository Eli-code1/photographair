import Foundation

/// Task 83 (the owner's scan of 2026-11-24: "Point the iPad at the walls on another side of the room too." was on screen
/// for 0.26 s): a hint during the scan shows only once it has held for `appearAfterSeconds`, and then stays at least
/// `stayAtLeastSeconds`, so every hint can be read and none flickers.
public struct HintSteadiness: Equatable, Sendable {
    public static let appearAfterSeconds: TimeInterval = 1.5
    public static let stayAtLeastSeconds: TimeInterval = 3

    private var candidate: String?
    private var candidateSince: TimeInterval = 0
    private var shownText: String?
    private var shownSince: TimeInterval = 0

    public init() {}

    /// The hint to show at `seconds`, given what the rules say now (`raw`).
    public mutating func shown(for raw: String?, at seconds: TimeInterval) -> String? {
        if raw != candidate {
            candidate = raw
            candidateSince = seconds
        }
        if let current = shownText, raw != current, seconds - shownSince < Self.stayAtLeastSeconds {
            return current
        }
        guard let raw else {
            shownText = nil
            return nil
        }
        if raw == shownText { return raw }
        if seconds - candidateSince >= Self.appearAfterSeconds {
            shownText = raw
            shownSince = seconds
            return raw
        }
        shownText = nil
        return nil
    }
}
