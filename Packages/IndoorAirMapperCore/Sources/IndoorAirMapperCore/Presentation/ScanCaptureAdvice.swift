import Foundation

/// Something about a running capture that the user should know now, not on the completion screen.
public enum ScanCaptureProblem: Equatable, Sendable {
    /// The iPad lost its place in the room.
    case positionLost
    /// The iPad has been getting ready for longer than a session normally needs.
    case startingUp
    case movingTooFast
    case tooLittleDetail
    case wallsMissing
    case secondWallDirectionMissing
    case floorMissing
}

/// What is said during a capture, and what "Finish Room" still needs.
///
/// Everything here can be known while the capture runs: how well the iPad knows its place, how long the capture
/// has run, and what the samples taken so far cover. Task 109 (the owner: "please remove the keep scanning timer"): no
/// minimum time locks "Finish Room" and nothing counts seconds; a tap that comes before the walls and the floor were
/// seen asks first (`finishQuestion`). Whether the room model lines up with the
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

    /// The problems of the capture, the most urgent first. `whenFinishing` is for a tap on "Finish Room" and the
    /// recording of the end: what was not seen counts from the first second then, so a tap in the first seconds asks
    /// about the walls and the floor too (task 109). Only the hints wait for `coverageGraceSeconds`.
    public static func problems(
        tracking: TrackingCondition,
        secondsTrackingNotNormal: TimeInterval,
        coverage: ScanCoverage,
        elapsedSeconds: TimeInterval,
        whenFinishing: Bool = false
    ) -> [ScanCaptureProblem] {
        var problems: [ScanCaptureProblem] = []
        let hasStarted = whenFinishing || elapsedSeconds >= coverageGraceSeconds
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
        let lockIsOver = troubleSeconds > longestFinishLockSeconds
        for problem in problems {
            switch problem {
            case .positionLost where !lockIsOver:
                return "Wait for the iPad to find its place again before you finish."
            case .startingUp where !lockIsOver:
                return "Give the iPad a moment to get ready before you finish."
            case .positionLost, .startingUp:
                return "The iPad hasn't found its place again. You can still finish (the scan gets checked afterwards)."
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
        guard !missing.isEmpty else { return nil }
        let list = "Still missing: " + missing.joined(separator: ", ") + "."
        // Without the floor the check goes by the walls. Without the walls it cannot be made.
        if problems.contains(.wallsMissing) || problems.contains(.secondWallDirectionMissing) {
            return list + " Without them the scan can't be checked."
        }
        return list + " Without it the floor height can't be checked."
    }
}

/// What "Finish Room" asks when something was hardly seen. The user decides.
public struct ScanFinishQuestion: Equatable, Sendable {
    /// What was hardly seen: "The floor was hardly seen."
    public var title: String
    /// What to do about it, with both choices.
    public var advice: String
    public var keepScanningTitle: String
    public var finishAnywayTitle: String

    public init(title: String, advice: String, keepScanningTitle: String = "Keep Scanning", finishAnywayTitle: String = "Finish Anyway") {
        self.title = title
        self.advice = advice
        self.keepScanningTitle = keepScanningTitle
        self.finishAnywayTitle = finishAnywayTitle
    }

    /// The whole question in one text.
    public var message: String { title + " " + advice }
}

public extension ScanCaptureAdvice {
    /// What a tap on "Finish Room" asks first. Nil when it finishes right away.
    ///
    /// The button is never off for something that was hardly seen: a room can have no floor
    /// in sight, and the user knows their room. But they are told before the capture ends, while
    /// they can still do something about it, and they decide.
    static func finishQuestion(for problems: [ScanCaptureProblem], troubleSeconds: TimeInterval = 0) -> ScanFinishQuestion? {
        guard isFinishAllowed(with: problems, troubleSeconds: troubleSeconds) else { return nil }
        let floor = problems.contains(.floorMissing)
        let both = "Point it at them for a moment, or finish anyway."
        if problems.contains(.wallsMissing) {
            return floor
                ? ScanFinishQuestion(title: "The iPad barely saw the walls and the floor.", advice: both)
                : ScanFinishQuestion(
                    title: "The iPad barely saw the walls.",
                    advice: "Point it at the walls for a moment, or finish anyway."
                )
        }
        if problems.contains(.secondWallDirectionMissing) {
            return floor
                ? ScanFinishQuestion(title: "The iPad only saw walls on one side, and barely saw the floor.", advice: both)
                : ScanFinishQuestion(
                    title: "The iPad only saw walls on one side.",
                    advice: "Point it at the walls on another side for a moment, or finish anyway."
                )
        }
        guard floor else { return nil }
        return ScanFinishQuestion(
            title: "The iPad barely saw the floor.",
            advice: "Point it at the floor for a moment, or finish anyway."
        )
    }
}

/// What the recording says about a running capture. One for every capture.
///
/// In the field the recording of a capture of 89 seconds had no line about its warnings. The
/// line was written for a change only, and that capture had no warning from its first moment
/// to its last, so nothing ever changed. Whether the warnings had been shown could not be
/// told from the recording. So the first state is written too, and the end of the capture
/// with what was seen.
public struct ScanCaptureRecord: Sendable {
    /// What the last line said. Nil before the first line, `.some(nil)` after "none".
    private var written: String??

    public init() {}

    /// The line for what the user is told now. Nil when the line before said the same.
    public mutating func line(warning: String?, tracking: TrackingCondition, coverage: ScanCoverage) -> String? {
        if let written, written == warning {
            return nil
        }
        written = .some(warning)
        return "capture warning: \(warning ?? "none") [tracking=\(tracking.rawValue) \(Self.describe(coverage))]"
    }

    public static func endLine(after seconds: TimeInterval, coverage: ScanCoverage, problems: [ScanCaptureProblem]) -> String {
        "capture ended after \(Int(max(seconds, 0))) s [\(describe(coverage))] missing: \(missing(in: problems))"
    }

    public static func questionLine(for problems: [ScanCaptureProblem], coverage: ScanCoverage) -> String {
        "finish asked, missing: \(missing(in: problems)) [\(describe(coverage))]"
    }

    public static func answerLine(finishesAnyway: Bool) -> String {
        "finish asked, answer: \(finishesAnyway ? "finish anyway" : "keep scanning")"
    }

    private static func describe(_ coverage: ScanCoverage) -> String {
        "walls=\(coverage.wallSampleCount) directions=\(coverage.wallDirectionCount) floor=\(coverage.floorSampleCount)"
    }

    private static func missing(in problems: [ScanCaptureProblem]) -> String {
        let names = problems.compactMap { problem -> String? in
            switch problem {
            case .wallsMissing: return "walls"
            case .secondWallDirectionMissing: return "second side of walls"
            case .floorMissing: return "floor"
            case .positionLost, .startingUp, .movingTooFast, .tooLittleDetail: return nil
            }
        }
        return names.isEmpty ? "nothing" : names.joined(separator: ", ")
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
        case .continueToAnnotation: return ScanCompletionText.placeButton
        case .continueAnyway: return "Continue Anyway"
        case .continueUnchecked: return "Continue"
        case .scanAgain: return "Scan Again"
        case .done: return ScanCompletionText.laterButton
        }
    }
}

public extension ScanRules {
    static let completionMessageWhilePositionIsNotConfirmed = "Tap Check Position and look around slowly at the walls and the floor, so the iPad can find its place in the room. "
        + "Your scan is saved, and placing opens once the iPad has its place."

    /// Shown on the completion screen while "Check Position" runs.
    static let completionMessageWhileCheckingPosition = "Look around slowly at the walls and the floor while the iPad finds its place in the room."

    /// Shown on the completion screen when "Check Position" is not offered any more.
    static let completionMessageWhenPlacingIsOver = "Use Review in 3D to add or move things: "
        + "placing with the camera is over for this room, but the scan is saved."

    static let scanAgainReplacesNote = "Scan Again replaces this scan, so try Check Position first."

    /// Shown under the buttons whenever the position is not confirmed and Scan Again is offered.
    static func scanAgainNote(canCheckPosition: Bool) -> String {
        canCheckPosition ? scanAgainReplacesNote : "Scan Again makes a new scan in place of this one."
    }

    /// RoomPlan returns an empty room without an error when it saw too little, for example when
    /// the iPad was not moved. The user must not be left thinking the walls were captured.
    static let emptyScanWarning = "Scan the room again and walk the whole way around it this time.\n\n"
        + "This scan found no walls or floor."

    /// Spec §134: the room is kept even though the model file is missing.
    static let modelFileWarning = "You can go on: the scan is saved, and you can review it and place things in it.\n\n"
        + "The 3D model file (room.usdz) couldn't be made this time. Scanning the room again later will create it."

    /// What is offered under "More": scanning again, for a scan with small findings. It is
    /// not on the first view, because nothing about the scan asks for it.
    static func completionActionsUnderMore(frameIsVerified: Bool, findingKind: ScanFindingKind?) -> [ScanCompletionAction] {
        frameIsVerified && findingKind == .small ? [.scanAgain] : []
    }

    // The lines under "More" for small findings. Each says what it means for the user.
    // Nothing is to be done, so none of them asks for anything.

    /// The check does not know why one wall reads badly: things in front of it, or glass or
    /// slats that the room model does not have as a window or an opening (task 43). So the
    /// line names what it may be. For one wall excused; since tasks 91 and 125 two or three can
    /// be (`clutteredWallsNote`).
    static let clutteredWallNote = "One wall couldn't be read well (glass, slats, or things in front of it, probably). "
        + "It doesn't change the result."

    /// Task 125: the same line when the check excused walls on more than one side (a direction of
    /// walls can be more than one wall, so it counts sides). At most three: one pair of facing
    /// sides and one more side.
    static func clutteredWallsNote(count: Int) -> String {
        guard count > 1 else { return clutteredWallNote }
        let words = [2: "two", 3: "three", 4: "four"]
        return "Walls on \(words[count] ?? String(count)) sides couldn't be read well (glass, slats, or things in front of them, "
            + "probably). It doesn't change the result."
    }

    /// The line under "More" for a small finding of this result, with the number of walls the
    /// check excused.
    static func note(for finding: ScanFinding, of result: ScanAlignmentResult?) -> String? {
        guard finding == .clutteredWall, let result else { return note(for: finding) }
        return clutteredWallsNote(count: ScanFindings.clutteredWallCount(of: result))
    }

    static let wallHardlySeenNote = "One wall was barely seen, which doesn't change the result."

    static let floorHeightNote = "The floor height couldn't be read well, so heights above the floor "
        + "come from the room model."

    static let floorNotJudgedNote = "The floor was barely seen, so heights above the floor come from the room model."

    static let noFloorInModelNote = "The room model has no floor, so heights above the floor can't be given for this room."

    /// The line under "More" for a small finding, nil for a serious one. No default: a new
    /// finding without an answer does not compile.
    static func note(for finding: ScanFinding) -> String? {
        switch finding {
        case .clutteredWall: return clutteredWallNote
        case .wallHardlySeen: return wallHardlySeenNote
        case .floorHeightDoesNotMatch: return floorHeightNote
        case .floorNotJudged: return floorNotJudgedNote
        case .noFloorInModel: return noFloorInModelNote
        case .wallsDoNotMatch, .wallsNotChecked, .wallsOnOneSideOnly, .noDepthData, .placeLostAtTheEnd, .simulatedCapture,
             .floorHeightChanged:
            return nil
        }
    }

    /// What the check of a scan has to say on the completion screen, nil for a scan that passed.
    static func completionAlignmentMessage(
        verdict: ScanAlignmentVerdict?, notChecked: ScanAlignmentNotCheckedReason?, result: ScanAlignmentResult?
    ) -> String? {
        switch verdict {
        case .aligned:
            return nil
        case .suspect:
            return result.flatMap(alignmentMessage(for:)) ?? alignmentSuspectMessage
        case .insufficientData:
            if notChecked == nil, let message = result.flatMap(alignmentMessage(for:)) {
                return message
            }
            return alignmentUncheckedMessage(reason: notChecked)
        case nil:
            return alignmentMissingMessage
        }
    }

    /// While the position of the iPad is not confirmed, checking it is the first offer and
    /// scanning again the last: the scan itself is saved and may be fine.
    ///
    /// A scan with small findings only has the buttons of a scan that is fine: going on is
    /// the main button, and nothing is asked. "Scan Again" is under "More" then
    /// (`completionActionsUnderMore`).
    static func completionActions(
        verdict: ScanAlignmentVerdict?,
        frameIsVerified: Bool,
        canCheckPosition: Bool,
        findingKind: ScanFindingKind? = nil
    ) -> [ScanCompletionAction] {
        guard frameIsVerified else {
            return (canCheckPosition ? [.checkPosition] : []) + [.done, .scanAgain]
        }
        if findingKind == .small {
            return [.continueToAnnotation, .done]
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

/// One thing the scan completion screen says.
public struct ScanCompletionNotice: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case choiceError
        /// What the check of the scan found.
        case alignment
        /// About what was saved.
        case warning
        /// Good to know, nothing to do.
        case note
    }

    public var text: String
    public var kind: Kind

    public init(text: String, kind: Kind) {
        self.text = text
        self.kind = kind
    }
}

/// The sign at the top of the scan completion screen. None of them is a warning sign.
public enum ScanCompletionSign: String, Sendable, CaseIterable {
    /// The green check mark: the scan can be used as it is.
    case done
    /// For a serious finding: scanning again is the advice.
    case again
    /// For a scan that could not be checked.
    case information

    public var symbolName: String {
        switch self {
        case .done: return "checkmark.circle.fill"
        case .again: return "arrow.clockwise.circle"
        case .information: return "info.circle"
        }
    }

    /// Only the check mark has the green of success. The others are in the grey of the app.
    public var isGreen: Bool { self == .done }

    /// The green check mark is for a scan that is fine or has small findings only. A
    /// serious finding and a scan without a result have the sign for "again", because scanning
    /// again is the advice. A scan that could not be checked has the information sign:
    /// going on is the main button there.
    public static func sign(verdict: ScanAlignmentVerdict?, findingKind: ScanFindingKind?) -> ScanCompletionSign {
        if verdict == .aligned || findingKind == .small {
            return .done
        }
        return verdict == .insufficientData ? .information : .again
    }
}

public extension ScanRules {
    /// The headline of every scan that was saved (design batch B). It says the state without
    /// alarm; the sign above it tells a scan that is fine from the others.
    static let completionTitle = "Room Scanned"
}

/// The scan completion screen: what it says and what it offers.
public struct ScanCompletionScreen: Equatable, Sendable {
    /// The sign at the top and the headline under it.
    public var sign: ScanCompletionSign = .done
    public var title: String = ScanRules.completionTitle

    public var notices: ScanCompletionNotices
    /// The buttons of the first view, the first is the main one.
    public var actions: [ScanCompletionAction]
    /// The buttons under "More".
    public var actionsUnderMore: [ScanCompletionAction]
    /// How much what the check found weighs today, nil when it found nothing.
    public var findingKind: ScanFindingKind?

    /// True when there is something under "More".
    public var hasMore: Bool { !notices.more.isEmpty || !actionsUnderMore.isEmpty }

    /// The title of the folded notices ("2 notes"), nil when there is no notice to fold. The
    /// buttons under it (Scan Again for small findings) fold with the notes.
    public var notesTitle: String? {
        notices.more.isEmpty ? nil : ScanCompletionText.notesTitle(count: notices.more.count)
    }

    public static func of(
        choiceError: String?,
        verdict: ScanAlignmentVerdict?,
        notChecked: ScanAlignmentNotCheckedReason?,
        result: ScanAlignmentResult?,
        positionIsConfirmed: Bool,
        canCheckPosition: Bool,
        warnings: [String]
    ) -> ScanCompletionScreen {
        // Without a verdict the result could not be saved. Nothing is small then.
        let kind = verdict == nil ? nil : result.flatMap { ScanFindings.kindToday(of: $0, notChecked: notChecked) }
        let sign = ScanCompletionSign.sign(verdict: verdict, findingKind: kind)
        return ScanCompletionScreen(
            sign: sign,
            title: ScanRules.completionTitle,
            notices: ScanCompletionNotices.of(
                choiceError: choiceError, verdict: verdict, notChecked: notChecked, result: result,
                positionIsConfirmed: positionIsConfirmed, warnings: warnings
            ),
            actions: ScanRules.completionActions(
                verdict: verdict, frameIsVerified: positionIsConfirmed, canCheckPosition: canCheckPosition, findingKind: kind
            ),
            actionsUnderMore: ScanRules.completionActionsUnderMore(frameIsVerified: positionIsConfirmed, findingKind: kind),
            findingKind: kind
        )
    }
}

/// What the scan completion screen says: one headline on the first view, the others under
/// "More". A scan that is fine has neither. What is only good to know is never the headline.
public struct ScanCompletionNotices: Equatable, Sendable {
    public var headline: ScanCompletionNotice?
    public var more: [ScanCompletionNotice]

    public var isEmpty: Bool { headline == nil && more.isEmpty }

    /// In the order of what to do first: a choice that was not saved, the check of the scan,
    /// then the warnings about what was saved, then the notes. While the position of the iPad
    /// is not confirmed, the check of the scan waits for it, and the screen has its own text.
    public static func of(
        choiceError: String?,
        verdict: ScanAlignmentVerdict?,
        notChecked: ScanAlignmentNotCheckedReason?,
        result: ScanAlignmentResult?,
        positionIsConfirmed: Bool,
        warnings: [String]
    ) -> ScanCompletionNotices {
        var urgent: [ScanCompletionNotice] = []
        if let choiceError {
            urgent.append(ScanCompletionNotice(text: choiceError, kind: .choiceError))
        }
        // What the check found, by the rule of today. Small findings are lines under "More".
        // Only a serious one is a message of the check.
        let findings = verdict == nil ? [] : (result.map { ScanFindings.today(of: $0, notChecked: notChecked) } ?? [])
        let isSerious = verdict != .aligned && ScanFindings.kind(of: findings) != .small
        if positionIsConfirmed, isSerious,
           let message = ScanRules.completionAlignmentMessage(verdict: verdict, notChecked: notChecked, result: result) {
            urgent.append(ScanCompletionNotice(text: message, kind: .alignment))
        }
        // What is for information is never the headline: the model file that could not be
        // made does not stop anything.
        urgent += warnings.filter { $0 != ScanRules.modelFileWarning }.map { ScanCompletionNotice(text: $0, kind: .warning) }
        let ordered = urgent

        var notes: [ScanCompletionNotice] = []
        if positionIsConfirmed, !isSerious {
            notes = findings.compactMap { ScanRules.note(for: $0, of: result) }.map { ScanCompletionNotice(text: $0, kind: .note) }
        }
        if warnings.contains(ScanRules.modelFileWarning) {
            notes.append(ScanCompletionNotice(text: ScanRules.modelFileWarning, kind: .note))
        }
        return ScanCompletionNotices(headline: ordered.first, more: Array(ordered.dropFirst()) + notes)
    }
}
