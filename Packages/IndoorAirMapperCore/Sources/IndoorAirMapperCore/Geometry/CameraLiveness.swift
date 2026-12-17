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

    /// Task 83 (the owner's scan of 2026-11-24): an edge swipe or a notification made the app inactive for 1.4 s in the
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

    // MARK: - Audit SCAN-3, the rest (task 100): moments shorter than the margin

    /// The newest frame of a running camera is about 0.05 s old (measured on an iPad Pro with iPadOS 26.5). A newest
    /// frame at most this old when the app is active again was taken by a camera that ran a moment ago.
    public static let runningFrameAgeSeconds: TimeInterval = 0.1
    /// A newest frame older than this during the watch after the return means the frames stopped. Well above a running
    /// camera's 0.05 s, and well below the 0.42 s a session took to deliver its first frame after a run
    /// (`WorldFrameConstants.cameraJumpQuietSecondsAfterRun`): a camera that stopped while the app was inactive can't
    /// deliver a new frame before its stall shows, so no frame from after a possible change of the world's origin is
    /// taken as one of the same capture.
    public static let stallAfterComingBackSeconds: TimeInterval = 0.25
    /// How long the frames are watched after the return.
    public static let watchAfterComingBackSeconds: TimeInterval = 1.0

    public enum InactiveMomentVerdict: Equatable, Sendable {
        /// The camera kept running: the moment is no interruption.
        case keptRunning
        case interrupted
        /// The frames are watched until this time (system uptime): a stall before it is an interruption, none is
        /// `keptRunning`. Until then nothing changes.
        case watchUntil(TimeInterval)
    }

    /// When the app is active again after a moment it was inactive during a scan. A frame seen by the poll while the
    /// app was inactive (`framesKeptComing`) decides at once, as since task 83. Without one, a frame from after the
    /// margin (task 91's read at the return), or a newest frame as young as a running camera's (a moment shorter than
    /// the margin), may be from a camera that kept running, or from one that stopped late in the moment: the frames
    /// are watched (`verdictWhileWatching`). Otherwise the frames stopped while the app was inactive.
    public static func verdictWhenActiveAgain(
        framesSeenWhileInactive: Bool, newestFrameTimestamp: TimeInterval?, inactiveSince: TimeInterval, now: TimeInterval
    ) -> InactiveMomentVerdict {
        if framesSeenWhileInactive { return .keptRunning }
        guard let timestamp = newestFrameTimestamp, timestamp.isFinite, inactiveSince.isFinite, now.isFinite else { return .interrupted }
        let age = now - timestamp
        // Review 2 of task 100, finding A: the return's read is the watch's first look, so a frame already older than
        // the stall limit is a stall now, before a restarted camera could deliver a fresh one to a late first look.
        if age > stallAfterComingBackSeconds { return .interrupted }
        let isYoung = age <= runningFrameAgeSeconds && age >= -largestSecondsAheadOfTheClock
        if isYoung || framesKeptComing(newestFrameTimestamp: timestamp, inactiveSince: inactiveSince, now: now) {
            return .watchUntil(now + watchAfterComingBackSeconds)
        }
        return .interrupted
    }

    /// Review of task 100, item 2: two looks of the watch farther apart than this can't vouch that the camera never
    /// stopped and restarted in between (a stall shows 0.25 s after the last frame, a restarted camera's first frame can
    /// come 0.42 s after the stop), so such a gap counts as an interruption.
    public static let largestGapBetweenLooksSeconds: TimeInterval = 0.42 - stallAfterComingBackSeconds

    /// One read of the newest frame during the watch, `previousLook` the time of the read before (the return's for the
    /// first). Nil while it goes on.
    public static func verdictWhileWatching(
        newestFrameTimestamp: TimeInterval?, now: TimeInterval, until: TimeInterval, previousLook: TimeInterval
    ) -> InactiveMomentVerdict? {
        guard let timestamp = newestFrameTimestamp, timestamp.isFinite, now.isFinite, until.isFinite, previousLook.isFinite else { return .interrupted }
        if now - previousLook > largestGapBetweenLooksSeconds { return .interrupted }
        let age = now - timestamp
        if age > stallAfterComingBackSeconds || age < -largestSecondsAheadOfTheClock { return .interrupted }
        return now >= until ? .keptRunning : nil
    }
}
