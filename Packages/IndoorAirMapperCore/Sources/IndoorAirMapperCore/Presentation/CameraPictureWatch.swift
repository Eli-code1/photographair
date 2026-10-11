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
/// camera that stalls makes any picture black, a picture drawn by the app too. Once given, the
/// verdict stays until `watchAgain()`: a fine picture can turn black later in the same opening
/// (review A, M6), a black one stays black.
public struct CameraPictureWatch: Equatable, Sendable {
    /// A picture darker than this is black. A dark room still reads well above it.
    public static let blackBelow = 0.02
    /// This many black ticks in a row make the verdict.
    public static let ticksToJudge = 3

    public enum Verdict: String, Equatable, Sendable {
        case watching
        case fine
        case black
    }

    public private(set) var verdict: Verdict
    private var blackTicks = 0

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
        guard verdict == .watching, cameraIsLive, let brightness, brightness.isFinite else { return nil }
        if brightness >= Self.blackBelow {
            verdict = .fine
            return .fine
        }
        blackTicks += 1
        guard blackTicks >= Self.ticksToJudge else { return nil }
        verdict = .black
        return .black
    }
}
