import Foundation
import simd

// Task 110 (the AR review "Finding the room again", option B1): after Apple's saved map found the
// room, the walls and the floor the depth sensor sees are slid onto the saved room
// (`FrameCorrectionEstimator`), so the come back measures and removes what is left of the
// offset instead of only passing or failing it. It replaces the height-only true floor shift on
// a come back: the height is corrected from the floor itself.
//
// Accuracy of the placed positions wins over speed (the controller, second review of the app side): a correction is
// skipped only when it is small (at most 5 cm and 1 degree) AND the check passes without it now. Anything larger is
// applied even when the check would pass, since every position placed on the visit would carry the offset.
//
// Task 118 and its review: in a room whose scan frame was measured at the end of its scan (`ScanFrameMeasured`), every
// check of a visit estimates and corrects, nothing is skipped because the check would pass anyway, and only a correction
// with strong evidence is applied and kept on its own (`ComeBackCorrection.evidence`). A room scanned before (its scan
// frame never measured) keeps the rule above, build 100's.

/// Whether a come back puts the frame back, and by how much at most.
public enum ComeBackCorrection {
    /// Tight limits to start with (the review): a larger offset is not corrected, and the come
    /// back goes on as before. Apple's map either finds the room to within centimeters or is off by
    /// far more (up to 1 m in build 73); only the first is safe to correct without a person.
    public static let largestShiftMeters: Float = 0.30
    public static let largestTurnDegrees: Float = 5
    /// A correction this small is not worth the wait for a turn or 10 s when the check passes without it. A judgment
    /// (the controller's): a few centimeters lie within what a person can mark by eye. Not tuned to any room. Task 118:
    /// only in rooms whose scan frame was never measured.
    public static let smallestWorthAWaitMeters: Float = 0.05
    public static let smallestWorthAWaitDegrees: Float = 1

    /// True when the correction is small enough to skip for a check that passes without it.
    public static func isTooSmallToWaitFor(_ correction: FrameCorrection) -> Bool {
        correction.movedMeters <= smallestWorthAWaitMeters && abs(correction.yawDegrees) <= smallestWorthAWaitDegrees
    }

    /// Whether the check passes now without a correction: the same step the check ends with, so never before its
    /// shortest time (second review, minor 3).
    public static func checkPassesNow(_ result: ScanAlignmentResult, secondsOfTheCheck: TimeInterval) -> Bool {
        FrameVerificationRules.step(result: result, elapsedSeconds: secondsOfTheCheck) == .passed
    }
    public enum Reason: String, Equatable, Sendable {
        /// Switched off by the launch argument (debug builds only).
        case switchedOff
        /// The session was not started from the saved map.
        case notAComeBack
        /// One correction per check.
        case alreadyCorrected
        /// The samples of the settle lie on the room already (under 2 cm and 0.3 degrees).
        case notNeeded
        /// The settle saw too little, or what it saw doesn't fit the walls well enough.
        case cannotTell
        /// More than 30 cm or 5 degrees.
        case outsideTheLimits
        /// The session refused to move the origin at that moment (the camera stalled, the frame was being put back
        /// onto the marker): nothing was applied (review of task 110, minor 2).
        case sessionNotReady
        /// The correction is small (`isTooSmallToWaitFor`) and the check passes by its ordinary rule on the samples of
        /// the settle already: it would only make the come back wait for a turn or for its time (the review's
        /// observation). The size stays in the detail, for the numbers. Rooms whose scan frame was never measured only.
        case passesWithoutIt
        /// Task 118: the estimate's own evidence is weak (`ComeBackCorrection.evidence`): not applied, so nothing waits
        /// for a confirming view (the flow audit's M1); the check goes on by its ordinary rule and the visit is logged
        /// as measured weakly. The size and the evidence stay in the detail.
        case weakEvidence
    }

    public enum Decision: Equatable, Sendable {
        case apply(FrameCorrection)
        case none(Reason, detail: String)

        public var correction: FrameCorrection? {
            if case .apply(let correction) = self { return correction }
            return nil
        }
    }

    public static func decision(
        estimate: FrameCorrectionEstimate, isComeBack: Bool, isEnabled: Bool, correctionsSoFar: Int, checkPassesWithoutIt: Bool = false
    ) -> Decision {
        guard isEnabled else { return .none(.switchedOff, detail: "") }
        guard isComeBack else { return .none(.notAComeBack, detail: "") }
        guard correctionsSoFar < FrameVerificationRules.maximumCorrectionsPerAttempt else { return .none(.alreadyCorrected, detail: "") }
        switch estimate {
        case .notNeeded:
            return .none(.notNeeded, detail: "")
        case .cannotTell(let reason):
            return .none(.cannotTell, detail: reason.rawValue)
        case .correction(let correction):
            guard isWithinTheLimits(correction) else {
                return .none(.outsideTheLimits, detail: sizeText(correction))
            }
            guard !(checkPassesWithoutIt && isTooSmallToWaitFor(correction)) else {
                return .none(.passesWithoutIt, detail: sizeText(correction))
            }
            return .apply(correction)
        }
    }

    /// What was really decided once the session was asked to move the origin: a correction it refused was not applied.
    public static func decision(_ decision: Decision, afterTheOriginMoved moved: Bool) -> Decision {
        guard case .apply(let correction) = decision, !moved else { return decision }
        return .none(.sessionNotReady, detail: sizeText(correction))
    }

    public static func isWithinTheLimits(_ correction: FrameCorrection) -> Bool {
        correction.movedMeters.isFinite && correction.yawDegrees.isFinite
            && correction.movedMeters <= largestShiftMeters && abs(correction.yawDegrees) <= largestTurnDegrees
    }

    /// "shift=0.031 m (x=-0.020 y=0.012 z=0.021) turn=0.6 degrees wallSamples=412 residual=0.012 m"
    public static func sizeText(_ correction: FrameCorrection) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        func number(_ value: Float, _ digits: Int = 3) -> String { String(format: "%.\(digits)f", locale: locale, value) }
        return "shift=\(number(correction.movedMeters)) m (x=\(number(correction.shift.x)) y=\(number(correction.shift.y)) "
            + "z=\(number(correction.shift.z))) turn=\(number(correction.yawDegrees, 2)) degrees "
            + "wallSamples=\(correction.matchedWallSamples) residual=\(number(correction.residualMeters)) m"
    }

    /// The flight recorder's line for every come back check, so that iPad sessions show how far
    /// off Apple's map really was.
    /// Second review of task 114, minor 2: the line when the confirmation didn't pass in its time, with how long it ran
    /// since the correction and how much of that restarts gave back (`FrameVerificationAttempt.timeGivenBack`).
    public static func takenBackLine(secondsSinceTheCorrection seconds: TimeInterval, givenBack: TimeInterval) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        let given = givenBack > 0.05
            ? String(format: " (%.1f s of that given back for restarts)", locale: locale, givenBack) : ""
        return String(format: "come back correction taken back, not confirmed in %.1f s since it was applied", locale: locale, seconds)
            + given + "; the check goes on as before, with its full time"
    }

    public static func recordLine(_ decision: Decision, settleSamples: Int) -> String {
        switch decision {
        case .apply(let correction):
            return "come back correction: applied \(sizeText(correction)) settleSamples=\(settleSamples)"
        case .none(let reason, let detail):
            return "come back correction: none reason=\(reason.rawValue)" + (detail.isEmpty ? "" : " \(detail)") + " settleSamples=\(settleSamples)"
        }
    }
}

/// Task 110: when a position check decides the come back's correction, and which checks are a come back's.
public extension ComeBackCorrection {
    /// Only the checks before the visit's first pass: a later check (an interruption during the visit) changes nothing.
    static func isAComeBackCheck(cameBackFromTheSavedMap: Bool, hasPassedAPositionCheck: Bool) -> Bool {
        cameBackFromTheSavedMap && !hasPassedAPositionCheck
    }

    /// Task 118 (the alignment audit's M3, review M2 and S4): in a room whose scan frame was measured, every check of a
    /// visit estimates and corrects (a come back's, a later one, one in the scan's own session). In a room whose scan
    /// frame was never measured, build 100's rule: a come back's checks before the visit's first pass, never one in the
    /// scan's own session (whose frame is the scan's, and the raw model may lie off it).
    static func correctsTheCheck(isEnabled: Bool, scanFrameIsKnown: Bool, isComeBackCheck: Bool) -> Bool {
        isEnabled && (scanFrameIsKnown || isComeBackCheck)
    }

    /// Once per check, the moment the pose has settled, from the samples of its settle (task 108). A check whose pose
    /// was settled from its start has no settle samples, so it decides after its shortest time.
    static func decidesNow(
        isComeBack: Bool, alreadyDecided: Bool, poseSettled: Bool, sampledWhileSettling: Bool, secondsOfTheCheck: TimeInterval
    ) -> Bool {
        guard isComeBack, !alreadyDecided, poseSettled else { return false }
        return sampledWhileSettling || secondsOfTheCheck >= FrameVerificationRules.minimumSeconds
    }
}

/// Task 110: the drawn markers are shifted by the true floor (`TrueFloorShift`) only while no
/// correction of the frame is in force. A come back that put the frame back corrected the height
/// from the floor itself, so nothing is shifted on top of it.
public extension TrueFloorShift {
    static func shift(after result: ScanAlignmentResult, inForce: Double, frameWasCorrected: Bool) -> Double {
        frameWasCorrected ? 0 : shift(after: result, inForce: inForce)
    }
}

/// What a come back measured, for the self test `comeBack`, the iPad drive and the recorder (the
/// review's success measures): time to placing, whether the room was found, the correction, the
/// two corners.
public struct ComeBackMeasures: Equatable, Sendable {
    public enum CornerUse: String, Equatable, Sendable {
        case notOffered, offered, used, linedUp, checkFailed
    }

    public var foundAfterSeconds: TimeInterval?
    public var placingOpenedAfterSeconds: TimeInterval?
    public var correction: FrameCorrection?
    public var correctionNone: ComeBackCorrection.Reason?
    public var correctionConfirmed: Bool?
    public var corners: CornerUse = .notOffered

    public init() {}

    public var roomWasFound: Bool {
        foundAfterSeconds != nil || corners == .linedUp
    }

    public mutating func decided(_ decision: ComeBackCorrection.Decision) {
        switch decision {
        case .apply(let applied):
            correction = applied
            correctionNone = nil
            correctionConfirmed = nil
        case .none(let reason, _):
            // A correction decided earlier in the visit stays the one measured.
            if correction == nil { correctionNone = reason }
        }
    }

    public var recordLine: String {
        let locale = Locale(identifier: "en_US_POSIX")
        func seconds(_ value: TimeInterval?) -> String { value.map { String(format: "%.1f", locale: locale, $0) } ?? "none" }
        let fix: String
        if let correction {
            fix = "correction=applied \(ComeBackCorrection.sizeText(correction)) confirmed=\(correctionConfirmed.map(String.init) ?? "pending")"
        } else {
            fix = "correction=none reason=\(correctionNone?.rawValue ?? "noCheck")"
        }
        return "come back measures: placingOpened=\(seconds(placingOpenedAfterSeconds)) s found=\(roomWasFound) "
            + "foundAfter=\(seconds(foundAfterSeconds)) s \(fix) corners=\(corners.rawValue)"
    }
}

/// Review of task 110, minor 7: the recorder's and the self test's lines when the room is in the session again. After
/// Line Up by Corners the marker was set on the origin the corners gave, so those lines say the corners set the room
/// (not the saved map), and count from Line Up by Corners with the time since the come back began beside it.
public enum ComeBackRecordLines {
    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// The start of the line when the marker is in the session; the app adds what ARKit said of the camera.
    public static func markerSeen(byCorners: Bool, seconds value: TimeInterval) -> String {
        byCorners
            ? "corner line up: the marker set on the corners' origin is in the session after \(seconds(value)) s since Line Up by Corners"
            : "come back: the marker of the map is in the session after \(seconds(value)) s"
    }

    /// The start of the line when the room is in the session again; the app adds the way there and the marker's offset.
    public static func roomFound(byCorners: Bool, seconds value: TimeInterval, secondsSinceTheComeBackBegan: TimeInterval?) -> String {
        guard byCorners else { return "come back: ROOM FOUND after \(seconds(value)) s" }
        return "corner line up: the room is set from the corners after \(seconds(value)) s since Line Up by Corners, "
            + "\(secondsSinceTheComeBackBegan.map(seconds) ?? "unknown") s since the come back began"
    }

    public static func selfTest(byCorners: Bool, seconds value: TimeInterval, secondsSinceTheComeBackBegan: TimeInterval?, trackingOnTheWay: String) -> String {
        guard byCorners else {
            return "comeBack found afterSeconds=\(seconds(value)) trackingOnTheWay=\(trackingOnTheWay)"
        }
        return "comeBack set by corners afterSeconds=\(seconds(value)) sinceComeBackSeconds=\(secondsSinceTheComeBackBegan.map(seconds) ?? "none") "
            + "trackingOnTheWay=\(trackingOnTheWay)"
    }
}
