import Foundation
import simd

/// Task 47: the search for vents during the scan sees only what the camera looks at, and people
/// scan the walls and do not look up. RoomPlan has no ceiling. So during a scan that searches for
/// vents, the capture hint asks once to look up at the ceiling, when the camera has not looked up
/// for `lookedUpSecondsNeeded` in all by `earliestSeconds` into the scan. It is information:
/// it never blocks finishing. It goes when the camera has looked up long enough, or after
/// `longestShownSeconds`, and it does not come back.
public struct ScanLookUpReminder: Equatable, Sendable {
    /// The camera looks up at this pitch above the horizon or more.
    public static let pitchDegreesUp: Double = 35
    public static let lookedUpSecondsNeeded: TimeInterval = 3
    public static let longestShownSeconds: TimeInterval = 15
    /// The reminder comes no earlier than this into the scan. Until task 109 this was the time "Finish Room"
    /// unlocked; the timer went, the time of the reminder stayed.
    public static let earliestSeconds: TimeInterval = 12
    /// Readings further apart than this (no camera frame in between) count this much at most.
    static let longestReadingGapSeconds: TimeInterval = 1
    public static let text = "Look up at the ceiling once so the app can find the vents up there."

    public let searchesForVents: Bool
    /// How long the camera has looked up so far in this scan.
    public private(set) var lookedUpSeconds: TimeInterval = 0
    private var lastReadingSeconds: TimeInterval?
    private var lastReadingWasUp = false
    /// When the hint came, in seconds since the scan started. Nil while it has not come.
    public private(set) var shownSinceSeconds: TimeInterval?

    public init(searchesForVents: Bool) {
        self.searchesForVents = searchesForVents
    }

    /// One reading of the camera: its pitch, nil without a frame. The time since the reading
    /// before counts as looking up when that one looked up.
    /// Task 83: the reminder comes once the walls are covered from enough sides (`wallsCovered`), when the person
    /// is ready to look up, rather than at a fixed time (in the owner's scans it came at 12 s while they still scanned the
    /// walls, and timed out unheeded). It comes anyway after `latestSecondsWithoutWalls`.
    public static let latestSecondsWithoutWalls: TimeInterval = 30

    public mutating func observe(pitchDegrees: Double?, elapsedSeconds: TimeInterval, wallsCovered: Bool = true) {
        guard elapsedSeconds.isFinite else { return }
        if let last = lastReadingSeconds, lastReadingWasUp, elapsedSeconds > last {
            lookedUpSeconds += min(elapsedSeconds - last, Self.longestReadingGapSeconds)
        }
        lastReadingSeconds = elapsedSeconds
        lastReadingWasUp = pitchDegrees.map { $0.isFinite && $0 >= Self.pitchDegreesUp } ?? false
        if searchesForVents, shownSinceSeconds == nil, lookedUpSeconds < Self.lookedUpSecondsNeeded,
           elapsedSeconds >= Self.earliestSeconds,
           wallsCovered || elapsedSeconds >= Self.latestSecondsWithoutWalls {
            shownSinceSeconds = elapsedSeconds
        }
    }

    public func isShown(elapsedSeconds: TimeInterval) -> Bool {
        guard let shownSinceSeconds else { return false }
        return lookedUpSeconds < Self.lookedUpSecondsNeeded && elapsedSeconds - shownSinceSeconds < Self.longestShownSeconds
    }

    /// The pitch of the camera above the horizon, from its pose (ARKit's world Y is up, the
    /// camera looks along its local -Z). Nil for a pose that is not usable.
    public static func pitchDegrees(cameraToWorld: simd_float4x4) -> Double? {
        let column = cameraToWorld.columns.2
        let forward = -SIMD3<Float>(column.x, column.y, column.z)
        let length = simd_length(forward)
        guard length.isFinite, length > 1e-6 else { return nil }
        return Double(asin(max(-1, min(1, forward.y / length)))) * 180 / .pi
    }
}

public extension ScanCaptureAdvice {
    /// What the capture hint says now: what the user should know about the capture first, the
    /// reminder to look up otherwise. The reminder is not a problem, so it never locks
    /// "Finish Room" and is never asked about.
    static func captureHint(for problems: [ScanCaptureProblem], lookUpReminderIsShown: Bool) -> String? {
        warning(for: problems) ?? (lookUpReminderIsShown ? ScanLookUpReminder.text : nil)
    }
}
