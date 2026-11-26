import Foundation

// Task 80: coming back to a room settles before it checks, and checks again quietly.
//
// Found in the field (the owner's room Huddle, build 66, 2026-10-15): the room was found 6.7 s
// after the come back began, the position check began 0.3 s later and failed, two seconds after
// that ARKit put the origin back by 3 cm and 0.22 degrees, the check started over on its own and
// passed 12 s later. The person saw about 23 s of "not ready" with a prompt. The samples of a
// check that begins while ARKit still settles are compared in a frame that is about to move.

/// Whether the pose of the iPad has been steady for long enough that a position check can
/// begin: tracking normal, and no correction of the origin above the quiet limits, for
/// `settleSeconds` in a row. The app feeds it what the monitor sees (`ARSessionManager`).
public struct PoseSettling: Equatable, Sendable {
    /// How long the pose has to be steady. A judgment, not a measurement.
    public static let settleSeconds: TimeInterval = 2.0
    /// A correction of the origin up to this much is quiet: it does not start the wait again.
    /// Measured jitter of the marker on a still iPad is 0.3 to 3.6 mm.
    public static let quietCorrectionMeters: Float = 0.01
    public static let quietCorrectionDegrees: Float = 0.1
    /// A pose that does not settle does not hold the check forever: after this long the check
    /// begins anyway, and it says what it finds.
    public static let longestWaitSeconds: TimeInterval = 10

    /// Since when the pose has been steady, nil while tracking is not normal.
    private var steadySince: TimeInterval?
    private var trackingIsNormal = false

    public init() {}

    /// Something moved the frame: a run of the session, an interruption, the room found again
    /// in its map, a break in the camera pose, the origin put back by the app.
    public mutating func disturbed(at time: TimeInterval) {
        steadySince = trackingIsNormal ? time : nil
    }

    /// The monitor put the origin back onto the marker by `deviation`.
    public mutating func originCorrected(by deviation: WorldFrameDeviation, at time: TimeInterval) {
        guard Self.isAboveQuietLimits(deviation) else { return }
        disturbed(at: time)
    }

    public static func isAboveQuietLimits(_ deviation: WorldFrameDeviation) -> Bool {
        deviation.positionMeters > quietCorrectionMeters || deviation.yawDegrees > quietCorrectionDegrees
    }

    /// What the newest frame says about tracking. Sent on every poll.
    public mutating func trackingObserved(_ condition: TrackingCondition, at time: TimeInterval) {
        let normal = condition == .normal
        if normal {
            if !trackingIsNormal || steadySince == nil {
                steadySince = time
            }
        } else {
            steadySince = nil
        }
        trackingIsNormal = normal
    }

    public func isSettled(at time: TimeInterval) -> Bool {
        guard let steadySince else { return false }
        return time - steadySince >= Self.settleSeconds
    }

    /// How long the pose has been steady, nil while tracking is not normal. For the recording.
    public func steadySeconds(at time: TimeInterval) -> TimeInterval? {
        steadySince.map { time - $0 }
    }

    /// Task 108: when the steady run of now began, nil while tracking is not normal. The check samples while the pose
    /// settles and keeps only the samples of this run (`FrameVerificationAttempt.poseSteady(since:at:)`).
    public var steadyRunBegan: TimeInterval? { steadySince }
}

/// How the checks run once the room was found, and when the screen offers Try again.
///
/// A failed check does not show Try again at once: the pose settles, and the check runs again
/// on its own, up to `quietChecks` checks in all. Only then does the screen offer Try again.
/// The checks count as attempts (`WorldFrameConstants.maximumVerificationAttempts`), so the
/// quiet ones never use up the last attempt: the person always gets one Try again before
/// placing closes for the visit.
public enum PositionCheckSequence {
    /// Checks again after a failed check, on their own, before the screen offers Try again.
    public static let quietRetries = 2
    /// Checks that run on their own in all: the first and its quiet retries, but never all of
    /// the attempts.
    public static var quietChecks: Int {
        min(1 + quietRetries, WorldFrameConstants.maximumVerificationAttempts - 1)
    }

    /// What a sequence starts counting from. Attempts used up before it count, so quiet checks can
    /// never take the attempts of the person's Try Again, and at most one short of the quiet checks,
    /// so a tap always runs a check.
    public static func checksCounted(failedAttempts: Int) -> Int {
        min(max(failedAttempts, 0), quietChecks - 1)
    }

    /// Task 108 (build 97 log: 1.8 s of settling with no sample, then the check's 1.5 s): the check runs while the
    /// pose settles, keeps only the samples of the steady run, and decides only once the pose is settled, so the wait
    /// and the sampling overlap. The check accepts what it accepted before.
    public static let samplesWhileThePoseSettles = true

    public enum Step: String, Equatable, Sendable {
        /// ARKit has not found the room in its map yet. Nothing to check.
        case findTheRoom
        /// Wait until the pose has been steady for `PoseSettling.settleSeconds`.
        case settle
        /// Run the position check.
        case check
        /// The quiet checks are used up, or a check cannot help: the screen offers Try again.
        case offerTryAgain
        /// The position is confirmed.
        case done
    }

    /// `checksRun` counts the checks that counted as attempts in this sequence. `lastOutcome`
    /// is how the last of them ended, nil before the first.
    public static func step(found: Bool, settled: Bool, checksRun: Int, lastOutcome: FrameVerificationOutcome?,
                            samplesWhileSettling: Bool = samplesWhileThePoseSettles) -> Step {
        guard found else { return .findTheRoom }
        switch lastOutcome {
        case .passed:
            return .done
        case .couldNotRun, .sawTooLittle, .sawTooLittleButItDisagrees, .brokenOff, .correctionStillToTakeBack:
            // No depth in any frame, the person looks elsewhere, or the session moved on: another
            // quiet check right now cannot help (`PositionCheckAuto` tries again after a pause).
            return .offerTryAgain
        case .failed, .correctionTakenBack, nil:
            break
        }
        guard checksRun < quietChecks else { return .offerTryAgain }
        return settled || samplesWhileSettling ? .check : .settle
    }
}
