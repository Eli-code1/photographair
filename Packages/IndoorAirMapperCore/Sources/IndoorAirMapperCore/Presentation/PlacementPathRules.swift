import Foundation

/// Build 78. A frame that became unverified while a camera screen shows is checked again without a
/// tap: the person put the iPad down, walked, or aimed at something plain for a few seconds, and all
/// it takes is looking at the room again. Placing stays closed until the check passes, and a check
/// only counts against the person when it saw enough to say the frame is off, so this can't use up
/// attempts by itself. A check that really failed waits for Try Again.
public enum PositionCheckAuto {
    /// Between a check that saw too little and the next one. A judgment, not a measurement.
    public static let secondsBetweenChecks: TimeInterval = 5

    /// `waitsForCheck`: the frame is unverified, no check runs, placing hasn't ended for this visit.
    /// `isBusy`: a form is open or the screen is getting ready. `secondsSinceLastCheckEnded` is nil
    /// when no check ended on this screen.
    public static func shouldStart(
        waitsForCheck: Bool, isBusy: Bool, trackingIsNormal: Bool,
        lastOutcome: FrameVerificationOutcome?, secondsSinceLastCheckEnded: TimeInterval?
    ) -> Bool {
        guard waitsForCheck, !isBusy, trackingIsNormal else { return false }
        switch lastOutcome {
        case .failed, .correctionTakenBack, .couldNotRun:
            return false
        case .passed, .sawTooLittle, .brokenOff, nil:
            break
        }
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
