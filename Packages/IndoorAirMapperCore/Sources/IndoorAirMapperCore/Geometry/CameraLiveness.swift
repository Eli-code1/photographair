import Foundation

/// Whether the camera of the AR session really runs.
///
/// Measured on an iPad Pro (M4) with iPadOS 26.5: a session can stop delivering frames without
/// any callback (it did when the view that RoomPlan captured with was released). Its last frame
/// stays readable and says tracking "normal". So the state of the session cannot be read from
/// the frame. The age of the newest frame tells: while the camera ran it was 0.05 s, after the
/// session had stopped it was 1.11 s and growing.
///
/// The age is the time of `ProcessInfo.processInfo.systemUptime` minus the timestamp of the
/// frame. Both count the same clock.
public enum CameraLiveness {
    /// A newest frame older than this does not show what the camera sees now.
    public static let stoppedAfterSeconds: TimeInterval = 1.0

    /// For this long after the session was run nothing is reported: a session that is being
    /// started, by the app or by RoomPlan, may deliver a few frames and pause before it
    /// really runs. A judgment, not a measurement.
    public static let startGraceSeconds: TimeInterval = 3.0

    /// The age is the difference of two clocks that are read at different moments, so a frame
    /// can seem a little younger than nothing. More than this means the clocks do not agree,
    /// and then the age says nothing: the frame does not count as live.
    public static let largestSecondsAheadOfTheClock: TimeInterval = 0.5

    /// Whether the newest frame may be read as what the camera sees now. Everything that reads
    /// a frame for tracking, for a raycast, or for a pose asks this first.
    public static func isLive(newestFrameAgeSeconds: TimeInterval?) -> Bool {
        guard let age = newestFrameAgeSeconds, age.isFinite else { return false }
        return age <= stoppedAfterSeconds && age >= -largestSecondsAheadOfTheClock
    }

    /// A frame that was captured after the session was last run.
    public static func isFresh(frameTimestamp: TimeInterval, lastRunTime: TimeInterval) -> Bool {
        frameTimestamp.isFinite && frameTimestamp > lastRunTime
    }

    /// Whether the session stopped although the app did not stop it. That is an interruption:
    /// the coordinate frame is unverified afterwards.
    ///
    /// No alarm before fresh frames arrived: right after a run there is no frame yet, or an
    /// old one from before. No alarm in the first seconds after a run. No alarm while the app
    /// is not active: iPadOS switches the camera off then, and that interruption is reported
    /// by itself.
    public static func hasStoppedByItself(
        newestFrameAgeSeconds: TimeInterval?,
        freshFramesSeenSinceLastRun: Bool,
        isAppActive: Bool,
        secondsSinceLastRun: TimeInterval = .infinity
    ) -> Bool {
        guard isAppActive, freshFramesSeenSinceLastRun, secondsSinceLastRun >= startGraceSeconds else { return false }
        return !isLive(newestFrameAgeSeconds: newestFrameAgeSeconds)
    }

    /// Task 83 (Eli's scan of 2026-11-24): an edge swipe or a notification made the app inactive for 1.4 s in the
    /// middle of a scan while the camera went on delivering frames (0.05 s old before and after). Counting that as an
    /// interruption left the room's position unconfirmed until the end, so the vent search stopped (19 pictures in a
    /// 21 s scan), the end-of-scan check was skipped and a tapped vent was not saved. During a scan the moment counts
    /// only when the camera really stopped while the app was inactive. Outside a scan nothing changes.
    public static func inactiveMomentInterrupts(isCapturing: Bool, framesKeptComing: Bool) -> Bool {
        !(isCapturing && framesKeptComing)
    }

    /// A frame taken this long after the app went inactive shows the camera kept running. A frame from just after
    /// can still be one the camera took before it stopped.
    public static let inactiveMarginSeconds: TimeInterval = 0.2

    /// Whether the newest frame was taken while the app was inactive, and so the camera kept running. Asked by the
    /// poll while the app is inactive, and once more when it is active again (task 91): during a capture the poll
    /// runs every 0.5 s, so a moment under about 0.7 s had no poll inside it and counted as an interruption. A frame
    /// that seems to lie in the future says nothing.
    public static func framesKeptComing(newestFrameTimestamp: TimeInterval?, inactiveSince: TimeInterval, now: TimeInterval) -> Bool {
        guard let timestamp = newestFrameTimestamp, timestamp.isFinite, inactiveSince.isFinite, now.isFinite else { return false }
        return timestamp > inactiveSince + inactiveMarginSeconds && timestamp <= now + largestSecondsAheadOfTheClock
    }
}
