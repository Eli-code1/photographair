import Foundation

/// Task 53: the map that the app saves with a scan finds the room again on a later visit only
/// when ARKit has mapped enough of it. So once the scan has run for `earliestSeconds` and the map is
/// still weak, the capture hint says once to move a little more. It is information: it never blocks
/// finishing, and finishing with a weak map is fine (the map is saved anyway). It goes when the
/// map is good, or after `longestShownSeconds`, and it does not come back.
public struct WorldMapCaptureHint: Equatable, Sendable {
    public static let text = "Move a little more so the app can find this room again later."
    public static let longestShownSeconds: TimeInterval = 15
    /// The hint comes no earlier than this into the scan, when the map has had a moment to grow. Until task 109 this
    /// was the time "Finish Room" unlocked; the timer went, the time of this hint stayed.
    public static let earliestSeconds: TimeInterval = 12
    /// Build 78: on the completion screen, while the map can still get better.
    public static let completionText = "Look around the room for a moment so the iPad can find it again later."

    /// The line of the completion screen, nil when the map is fine, when there's no map, or when
    /// a better map couldn't be saved now (`WorldMapSaveRule`: only while the frame is held). It
    /// never stands in the way of Later, and it goes by itself when a better map was saved.
    public static func completionLine(kept: WorldMappingStatus?, frameIsHeld: Bool) -> String? {
        guard let kept, !kept.isGoodForComingBack, frameIsHeld else { return nil }
        return completionText
    }

    /// When the hint came, in seconds since the scan started. Nil while it has not come.
    public private(set) var shownSinceSeconds: TimeInterval?
    private var mapIsGood = false

    public init() {}

    /// One reading of the mapping status of the newest frame.
    public mutating func observe(status: WorldMappingStatus, elapsedSeconds: TimeInterval) {
        guard elapsedSeconds.isFinite else { return }
        mapIsGood = status.isGoodForComingBack
        if shownSinceSeconds == nil, !mapIsGood, elapsedSeconds >= Self.earliestSeconds {
            shownSinceSeconds = elapsedSeconds
        }
        if mapIsGood, shownSinceSeconds != nil {
            // Gone for good: a short dip of the status later does not bring it back.
            shownSinceSeconds = -.infinity
        }
    }

    public func isShown(elapsedSeconds: TimeInterval) -> Bool {
        guard let shownSinceSeconds, !mapIsGood else { return false }
        return elapsedSeconds - shownSinceSeconds < Self.longestShownSeconds
    }
}

public extension ScanCaptureAdvice {
    /// What the capture hint says now: what the user should know about the capture first, then
    /// the reminder to look up, then the hint for the map (`WorldMapCaptureHint`). Neither of
    /// the last two is a problem, so they never lock "Finish Room" and are never asked about.
    static func captureHint(for problems: [ScanCaptureProblem], lookUpReminderIsShown: Bool, findAgainHintIsShown: Bool) -> String? {
        captureHint(for: problems, lookUpReminderIsShown: lookUpReminderIsShown)
            ?? (findAgainHintIsShown ? WorldMapCaptureHint.text : nil)
    }
}
