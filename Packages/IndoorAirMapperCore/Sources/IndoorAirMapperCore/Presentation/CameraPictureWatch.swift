import Foundation

/// Whether the camera view of the annotation screen shows the camera picture, judged from how
/// bright its own picture is in its first ticks (one a second).
///
/// Measured on the owner's iPad Pro 12.9 (iPadOS 26.4.2) on 2026-09-29: on every scan after
/// the iPad had slept between two rooms, the view read 0.000 in every tick while the session
/// delivered frames 0.05 s old with tracking normal. A lit room reads 0.3 to 0.6. The cause is
/// not known. The watch does not depend on it.
///
/// Only ticks count in which the camera delivers fresh frames and the view could be read: a
/// camera that stalls makes any picture black, a picture drawn by the app too. A black verdict
/// stays: the app already draws its own picture. A fine one does not: a fine picture can turn
/// black later in the same opening (review A, M6; field finding 22, where the picture went black
/// as a sheet opened). One live black tick while fine makes the watch watch again, and 3 black
/// ticks in a row make the picture black (task 63). `watchAgain()` does the same from outside.
public struct CameraPictureWatch: Equatable, Sendable {
    /// A picture darker than this is black. A dark room still reads well above it.
    public static let blackBelow = 0.02
    /// This many black ticks in a row make the verdict.
    public static let ticksToJudge = 3

    /// Seconds from one tick of the camera view to the next, by the verdict (task 63). Field
    /// finding 22 (build 57): the view ticked every 10 s after its first 8 ticks, so a picture
    /// that went black then took up to 30 s to be judged, and the screen closed first. While the
    /// watch has no verdict it ticks every second, so 3 black ticks take about 3 s at any time.
    public static let secondsWhileWatching: Double = 1
    /// A brightness read every 3 s is cheap; a fine picture that turns black is seen within 3 s.
    public static let secondsWhileFine: Double = 3
    /// The app draws its own picture; the ticks only record it.
    public static let secondsWhileBlack: Double = 10

    /// How long the camera view waits before its next tick.
    public var secondsToNextTick: Double {
        switch verdict {
        case .watching: Self.secondsWhileWatching
        case .fine: Self.secondsWhileFine
        case .black: Self.secondsWhileBlack
        }
    }

    public enum Verdict: String, Equatable, Sendable {
        case watching
        case fine
        case black
    }

    public private(set) var verdict: Verdict
    private var blackTicks = 0
    private var timesFoundFine = 0

    /// The picture is fine, and was fine before it was watched again (after `watchAgain()` or a
    /// black tick). The flight recorder writes a line when this tick made it so.
    public var isFoundFineAgain: Bool {
        verdict == .fine && timesFoundFine > 1
    }

    /// `knownBlack`: the view was found black before, at an earlier opening of the screen.
    public init(knownBlack: Bool = false) {
        verdict = knownBlack ? .black : .watching
    }

    /// The app is active again: a picture that was fine is judged anew, from no black tick. A
    /// black verdict stays, because the app already draws its own picture.
    public mutating func watchAgain() {
        blackTicks = 0
        if verdict == .fine { verdict = .watching }
    }

    /// Returns the verdict when this tick made it, nil when nothing changed.
    public mutating func observe(brightness: Double?, cameraIsLive: Bool) -> Verdict? {
        guard verdict != .black, cameraIsLive, let brightness, brightness.isFinite else { return nil }
        if verdict == .fine {
            guard brightness < Self.blackBelow else { return nil }
            verdict = .watching
            blackTicks = 0
        }
        if brightness >= Self.blackBelow {
            blackTicks = 0
            timesFoundFine += 1
            verdict = .fine
            return .fine
        }
        blackTicks += 1
        guard blackTicks >= Self.ticksToJudge else { return nil }
        verdict = .black
        return .black
    }
}
