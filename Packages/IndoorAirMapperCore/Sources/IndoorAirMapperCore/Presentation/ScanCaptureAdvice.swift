import Foundation

/// Something about a running capture that the user should know now, not on the completion screen.
public enum ScanCaptureProblem: Equatable, Sendable {
    /// The iPad lost its place in the room.
    case positionLost
    /// The iPad has been getting ready for longer than a session normally needs.
    case startingUp
    case movingTooFast
    case tooLittleDetail
    /// The capture has not run for the minimum time yet.
    case tooShort(secondsLeft: Int)
    case wallsMissing
    case secondWallDirectionMissing
    case floorMissing
}

/// What is said during a capture, and what "Finish Room" still needs.
///
/// Everything here can be known while the capture runs: how well the iPad knows its place, how long the capture
/// has run, and what the samples taken so far cover. Whether the room model lines up with the
/// camera can only be known after RoomPlan has made the model.
public enum ScanCaptureAdvice {
    /// Trouble for up to this long is not mentioned: it happens all the time while walking.
    public static let trackingMomentSeconds = PositionSensingAdvice.momentSeconds
    /// What is missing is mentioned after the capture has run for this long. At the start
    /// everything is missing.
    public static let coverageGraceSeconds: TimeInterval = 8

    /// "Finish Room" is locked at most this long for a place that stays lost. Afterwards
    /// finishing is allowed, and the check of the scan decides. Otherwise Cancel would be
    /// the only way out, and Cancel throws the capture away.
    public static let longestFinishLockSeconds: TimeInterval = 10

    /// The problems of the capture, the most urgent first.
    public static func problems(
        tracking: TrackingCondition,
        secondsTrackingNotNormal: TimeInterval,
        coverage: ScanCoverage,
        elapsedSeconds: TimeInterval
    ) -> [ScanCaptureProblem] {
        var problems: [ScanCaptureProblem] = []
        let hasStarted = elapsedSeconds >= coverageGraceSeconds
        // What is said, and when, is decided in one place for all screens.
        if PositionSensingAdvice.message(for: tracking, lastingSeconds: secondsTrackingNotNormal) != nil {
            switch tracking {
            case .normal, .noFrame:
                break
            case .relocalizing, .notAvailable:
                problems.append(.positionLost)
            case .initializing:
                problems.append(.startingUp)
            case .excessiveMotion, .limitedForUnknownReason:
                problems.append(.movingTooFast)
            case .insufficientFeatures:
                problems.append(.tooLittleDetail)
            }
        }

        let secondsLeft = ScanRules.secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds)
        if secondsLeft > 0 {
            problems.append(.tooShort(secondsLeft: secondsLeft))
        }
        guard hasStarted else { return problems }
        if !coverage.hasEnoughWalls {
            problems.append(.wallsMissing)
        } else if !coverage.hasEnoughDirections {
            problems.append(.secondWallDirectionMissing)
        }
        if !coverage.hasEnoughFloor {
            problems.append(.floorMissing)
        }
        return problems
    }

    /// The one thing to tell the user now, with what to do. Nil when there is nothing.
    public static func warning(for problems: [ScanCaptureProblem]) -> String? {
        for problem in problems {
            switch problem {
            case .positionLost:
                return PositionSensingAdvice.placeLost
            case .startingUp:
                return PositionSensingAdvice.gettingReady
            case .movingTooFast:
                return PositionSensingAdvice.moveSlowly
            case .tooLittleDetail:
                return PositionSensingAdvice.moreDetail
            case .wallsMissing:
                return "Point the iPad at the walls."
            case .secondWallDirectionMissing:
                return "Point the iPad at the walls on another side of the room too."
            case .floorMissing:
                return "Point the iPad at the floor too."
            case .tooShort:
                continue
            }
        }
        return nil
    }

    /// Whether "Finish Room" is enabled. What is missing does not lock it: a room can have no
    /// floor in sight. The hint says what finishing without it means. `troubleSeconds` is for
    /// how long the iPad has not known its place.
    public static func isFinishAllowed(with problems: [ScanCaptureProblem], troubleSeconds: TimeInterval = 0) -> Bool {
        !problems.contains { problem in
            switch problem {
            case .tooShort:
                return true
            case .positionLost, .startingUp:
                return troubleSeconds <= longestFinishLockSeconds
            case .movingTooFast, .tooLittleDetail, .wallsMissing, .secondWallDirectionMissing, .floorMissing:
                return false
            }
        }
    }

    /// What "Finish Room" still needs, shown next to the button. Nil when nothing is missing.
    public static func finishHint(for problems: [ScanCaptureProblem], troubleSeconds: TimeInterval = 0) -> String? {
        var missing: [String] = []
        var keepScanning: String?
        let lockIsOver = troubleSeconds > longestFinishLockSeconds
        for problem in problems {
            switch problem {
            case .positionLost where !lockIsOver:
                return "Wait until the iPad has found its place again before you finish."
            case .startingUp where !lockIsOver:
                return "Wait until the iPad is ready before you finish."
            case .positionLost, .startingUp:
                if !problems.contains(where: { if case .tooShort = $0 { return true } else { return false } }) {
                    return "The iPad has not found its place again. You can finish: the app checks the scan afterwards."
                }
            case .tooShort(let secondsLeft):
                keepScanning = "Keep scanning: \(secondsLeft) s"
            case .wallsMissing:
                missing.append("the walls")
            case .secondWallDirectionMissing:
                missing.append("walls on a second side")
            case .floorMissing:
                missing.append("the floor")
            case .movingTooFast, .tooLittleDetail:
                break
            }
        }
        guard !missing.isEmpty else { return keepScanning }
        let list = "Still missing: " + missing.joined(separator: ", ") + "."
        if let keepScanning {
            return keepScanning + ". " + list
        }
        return list + (missing.count == 1 ? " Without it" : " Without them") + " the app cannot check the scan."
    }
}

/// What the completion screen offers, in the order of the buttons. The first is the prominent one.
public enum ScanCompletionAction: Equatable, Sendable {
    /// Look around so the app can confirm where the iPad is in the room.
    case checkPosition
    case continueToAnnotation
    /// The check failed, the user continues.
    case continueAnyway
    /// The check could not be made, the user continues.
    case continueUnchecked
    case scanAgain
    case done

    public var title: String {
        switch self {
        case .checkPosition: return "Check Position"
        case .continueToAnnotation: return "Continue to Annotation"
        case .continueAnyway: return "Continue Anyway"
        case .continueUnchecked: return "Continue"
        case .scanAgain: return "Scan Again"
        case .done: return SessionLifetimeRules.doneButtonTitle
        }
    }
}

public extension ScanRules {
    static let completionMessageWhilePositionIsNotConfirmed = "Your room scan is saved. "
        + "The iPad's position in the room is not confirmed yet, so nothing can be placed for now. "
        + "Tap Check Position and look around slowly at the walls and the floor."

    static let scanAgainReplacesNote = "Scan Again replaces this scan. Use it only when Check Position does not help."

    /// Shown under the buttons whenever the position is not confirmed and Scan Again is offered.
    static func scanAgainNote(canCheckPosition: Bool) -> String {
        canCheckPosition ? scanAgainReplacesNote : "Scan Again replaces this scan."
    }

    /// While the position of the iPad is not confirmed, checking it is the first offer and
    /// scanning again the last: the scan itself is saved and may be fine.
    static func completionActions(
        verdict: ScanAlignmentVerdict?,
        frameIsVerified: Bool,
        canCheckPosition: Bool
    ) -> [ScanCompletionAction] {
        guard frameIsVerified else {
            return (canCheckPosition ? [.checkPosition] : []) + [.done, .scanAgain]
        }
        switch verdict {
        case .aligned:
            return [.continueToAnnotation, .done]
        case .suspect:
            return [.scanAgain, .continueAnyway, .done]
        case .insufficientData:
            // The scan may be fine, it only could not be checked. Scanning again is not the
            // first thing to offer for that.
            return [.continueUnchecked, .scanAgain, .done]
        case nil:
            return [.scanAgain, .done]
        }
    }
}
