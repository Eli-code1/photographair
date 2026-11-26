import Foundation

/// Build 78. A frame that became unverified while a camera screen shows is checked again without a
/// tap: the person put the iPad down, walked, or aimed at something plain for a few seconds, and all
/// it takes is looking at the room again. Placing stays closed until a check passes.
///
/// Every check starts with no samples, so each one is a fresh chance for a frame that's off to pass
/// on a lucky glance. So this is strictly limited: a few tries in a row, none once a check has seen a
/// surface that disagrees, and none once an attempt is used up, since the rest of the attempts are
/// the person's (`PositionCheckSequence`). After that the screen waits for Try Again.
public enum PositionCheckAuto {
    /// Between a check that saw too little and the next one. A judgment, not a measurement.
    public static let secondsBetweenChecks: TimeInterval = 5
    /// How many checks start by themselves before a tap has to ask again. A judgment: enough to
    /// cover someone who was still looking at the wrong thing. Not tuned to any room.
    public static let mostChecksInARowWithoutATap = 2

    /// Whatever the pause and the screen say: whether the next check would start by itself.
    /// While this is true Try Again isn't offered, since it wouldn't add anything.
    public static func startsByItselfSoon(
        waitsForCheck: Bool, trackingIsNormal: Bool, lastOutcome: FrameVerificationOutcome?,
        automaticChecksInARow: Int, failedAttempts: Int
    ) -> Bool {
        guard waitsForCheck, trackingIsNormal, failedAttempts == 0, automaticChecksInARow < mostChecksInARowWithoutATap else { return false }
        switch lastOutcome {
        case .failed, .correctionTakenBack, .correctionStillToTakeBack, .couldNotRun, .sawTooLittleButItDisagrees:
            return false
        case .passed, .sawTooLittle, .brokenOff, nil:
            return true
        }
    }

    /// `waitsForCheck`: the frame is unverified, no check runs, placing hasn't ended for this visit.
    /// `isBusy`: a form is open or the screen is getting ready. `secondsSinceLastCheckEnded` is nil
    /// when no check ended on this screen.
    public static func shouldStart(
        waitsForCheck: Bool, isBusy: Bool, trackingIsNormal: Bool,
        lastOutcome: FrameVerificationOutcome?, secondsSinceLastCheckEnded: TimeInterval?,
        automaticChecksInARow: Int, failedAttempts: Int
    ) -> Bool {
        guard !isBusy, startsByItselfSoon(
            waitsForCheck: waitsForCheck, trackingIsNormal: trackingIsNormal, lastOutcome: lastOutcome,
            automaticChecksInARow: automaticChecksInARow, failedAttempts: failedAttempts
        ) else { return false }
        guard let seconds = secondsSinceLastCheckEnded else { return true }
        return seconds >= secondsBetweenChecks
    }
}

/// Build 78. Whether the middle of the screen has a surface the iPad can measure, while the Place
/// button shows. The button stays on, since a moment later the aim may be fine, and a line says what
/// to do once the aim has had no surface for longer than a moment.
public struct AimWatch: Equatable, Sendable {
    public static let quietSeconds: TimeInterval = PositionSensingAdvice.momentSeconds
    public static let noSurfaceLine = "Step back a little, or aim at something solid next to it: the iPad can't measure this spot."

    private var missingSince: TimeInterval?

    public init() {}

    public mutating func observe(surfaceInAim: Bool, at time: TimeInterval) {
        if surfaceInAim {
            missingSince = nil
        } else if missingSince == nil {
            missingSince = time
        }
    }

    public mutating func reset() {
        missingSince = nil
    }

    public func line(at time: TimeInterval) -> String? {
        guard let missingSince, time - missingSince > Self.quietSeconds else { return nil }
        return Self.noSurfaceLine
    }
}
