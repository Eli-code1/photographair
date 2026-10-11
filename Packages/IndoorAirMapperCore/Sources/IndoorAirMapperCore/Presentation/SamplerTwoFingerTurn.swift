import Foundation

/// Task 55 (review B, C1): two fingers that zoom or pan always turn a few degrees too, so a turn
/// is taken only when it is clearly meant: the fingers turned past `thresholdRadians` while the
/// pinch stayed within `maximumScaleChange` and the middle of the fingers moved less than
/// `maximumPanPoints`. Used by the review and by the live view.
public enum SamplerTwoFingerTurnRule {
    /// THE CONTROLLER'S CHOICE: more than a zooming hand turns, less than a step and a half.
    public static let thresholdRadians: Float = 8 * .pi / 180
    /// THE CONTROLLER'S CHOICE: a pinch scale this far from 1 is a zoom.
    public static let maximumScaleChange: Float = 0.10
    /// THE CONTROLLER'S CHOICE: the fingers' middle moved this far, in screen points, is a pan.
    public static let maximumPanPoints: Float = 20

    /// `scale`: the pinch since the fingers landed, 1 unchanged. `panPoints`: how far the middle of
    /// the fingers moved since then.
    public static func appliesTurn(rotationRadians: Float, scale: Float, panPoints: Float) -> Bool {
        guard rotationRadians.isFinite, scale.isFinite, panPoints.isFinite else { return false }
        return abs(rotationRadians) >= thresholdRadians && isStill(scale: scale, panPoints: panPoints)
    }

    static func isStill(scale: Float, panPoints: Float) -> Bool {
        abs(scale - 1) <= maximumScaleChange && abs(panPoints) < maximumPanPoints
    }
}

/// One two-finger gesture. It is decided once: a zoom or a pan before the turn passed the
/// threshold stays a zoom or a pan, and a turn once taken follows the fingers to the end.
public struct SamplerTwoFingerTurn: Equatable, Sendable {
    private enum Decision: Equatable, Sendable { case open, turn, notATurn }
    private var decision = Decision.open

    public init() {}

    public var isApplied: Bool { decision == .turn }

    /// Returns whether the gesture turns the sampler now.
    @discardableResult
    public mutating func update(rotationRadians: Float, scale: Float, panPoints: Float) -> Bool {
        guard decision == .open else { return isApplied }
        if SamplerTwoFingerTurnRule.appliesTurn(rotationRadians: rotationRadians, scale: scale, panPoints: panPoints) {
            decision = .turn
        } else if !SamplerTwoFingerTurnRule.isStill(scale: scale, panPoints: panPoints) || !scale.isFinite || !panPoints.isFinite {
            decision = .notATurn
        }
        return isApplied
    }
}
