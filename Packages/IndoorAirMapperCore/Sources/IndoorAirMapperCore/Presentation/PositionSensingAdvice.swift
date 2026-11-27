import Foundation

/// The ONE place for what the user is told when the iPad has trouble knowing where it is in
/// the room. The scan screen, the annotation screen, and the room screen all show these texts.
///
/// From the owner: people do not know what "tracking quality reduced" means. So:
/// - A message is shown only when the user can do something about it.
/// - It says what to do, in one short sentence, and names no cause in technical words. The
///   words "tracking", "world frame", "coordinate frame", "relocalizing", and "features" never
///   appear on screen (a package test reads every text for them).
/// - A limitation that goes away by itself within a moment shows nothing.
/// - While everything is fine there is no message at all.
///
/// The value stored with a position (`trackingQualityAtPlacement`) is data and does not change.
public enum PositionSensingAdvice {
    /// A limitation that lasted no longer than this shows nothing.
    public static let momentSeconds: TimeInterval = 1.5
    /// Every session needs a moment to get ready. Nothing is said about that for this long.
    public static let startUpQuietSeconds: TimeInterval = 3

    public static let moveSlowly = "Move the iPad a bit more slowly."
    public static let moreDetail = "Point the iPad at something with more detail, like furniture or a doorway."
    static let lostPlace = "The iPad lost its place in the room."
    static let pointAtScannedPart = "Point it back at a part of the room you've already scanned."
    public static let placeLost = lostPlace + " " + pointAtScannedPart
    /// Task 120 (audit S2): the same on a camera screen, as what to do. "Lost" frightened, though nothing is lost.
    public static let placeLostOnCamera = "Point the iPad at a part of the room you scanned, so it can find its place again."
    public static let gettingReady = "Getting ready. Move the iPad slowly from side to side."

    /// The same as `placeLost`, in the form of the app's error messages: what happened, then what
    /// to do, in one paragraph (design E, review D, N2). Shown when a position could not be determined.
    public static let placementRefused = lostPlace + " " + pointAtScannedPart

    /// Whether a position may be placed in this condition, as far as the condition goes.
    public static func allowsPlacing(_ condition: TrackingCondition) -> Bool {
        PlacementPolicy.isAllowed(tracking: condition, frameState: .held, isSessionRunning: true, isBlocked: false)
    }

    /// Whether the condition stands in the way of what the user is doing. During a scan every
    /// condition does: looking elsewhere or moving slower is what the user should do then.
    /// While placing, only a condition in which placing is refused does. Example: a vent on a
    /// plain ceiling shows little detail. Placing is allowed there, and the user cannot point
    /// the iPad elsewhere while aiming at the vent, so nothing is said.
    public static func blocksTheUser(_ condition: TrackingCondition, isScanning: Bool) -> Bool {
        isScanning || !allowsPlacing(condition)
    }

    /// What to tell the user, nil for nothing. `lastingSeconds` is for how long the iPad has
    /// been in this kind of trouble without a break. `blocksTheUser` says whether the
    /// condition stands in the way of what the screen is for (`blocksTheUser(_:isScanning:)`).
    /// A condition that blocks nothing is never mentioned.
    public static func message(for condition: TrackingCondition, lastingSeconds: TimeInterval, blocksTheUser: Bool = true) -> String? {
        guard blocksTheUser else { return nil }
        switch condition {
        case .normal, .noFrame:
            return nil
        case .initializing:
            return lastingSeconds > startUpQuietSeconds ? gettingReady : nil
        case .excessiveMotion, .limitedForUnknownReason:
            // When the iPad gives no reason, moving slowly is what helps most often.
            return lastingSeconds > momentSeconds ? moveSlowly : nil
        case .insufficientFeatures:
            return lastingSeconds > momentSeconds ? moreDetail : nil
        case .relocalizing, .notAvailable:
            return lastingSeconds > momentSeconds ? placeLost : nil
        }
    }
}

/// Keeps count of how long the trouble has lasted, for a screen that reads the condition again
/// and again.
public struct PositionSensingWatch: Sendable {
    private var troubleSince: TimeInterval?
    private var wasStartingUp = false

    public init() {}

    public mutating func reset() {
        troubleSince = nil
        wasStartingUp = false
    }

    /// For how long the iPad has been in trouble at `time`, 0 while everything is fine.
    public func secondsNotNormal(at time: TimeInterval) -> TimeInterval {
        troubleSince.map { max(time - $0, 0) } ?? 0
    }

    /// Takes the condition of this moment and returns what to tell the user, nil for nothing.
    public mutating func observe(_ condition: TrackingCondition, at time: TimeInterval, blocksTheUser: Bool = true) -> String? {
        switch condition {
        case .normal, .noFrame:
            reset()
            return nil
        case .initializing:
            if troubleSince == nil || !wasStartingUp {
                troubleSince = time
            }
            wasStartingUp = true
        case .excessiveMotion, .insufficientFeatures, .limitedForUnknownReason, .relocalizing, .notAvailable:
            // Getting ready is not trouble. What follows it is counted from its own start.
            if troubleSince == nil || wasStartingUp {
                troubleSince = time
            }
            wasStartingUp = false
        }
        return PositionSensingAdvice.message(
            for: condition, lastingSeconds: secondsNotNormal(at: time), blocksTheUser: blocksTheUser
        )
    }
}
