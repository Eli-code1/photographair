import Foundation
import simd

/// Task 58: the one small round button each outline carries during the scan. An X while the
/// outline is not marked ("Not a vent": the candidate is rejected), a check once it is marked (a tap
/// takes the mark back). Never both, never a word on the screen.
public enum VentHighlightBadge: String, Equatable, Sendable {
    case dismiss, check

    public var symbolName: String {
        switch self {
        case .dismiss: return "xmark"
        case .check: return "checkmark"
        }
    }

    /// For VoiceOver only.
    public var accessibilityLabel: String {
        switch self {
        case .dismiss: return VentHighlightPlanner.dismissLabel
        case .check: return VentHighlightPlanner.markedLabel
        }
    }
}

public extension VentHighlight {
    var badge: VentHighlightBadge { isMarked ? .check : .dismiss }
}

/// Where the badge goes: on the outline's top right corner as it shows on screen, kept inside the
/// view's safe area with its whole hit area, so it never covers what is drawn at the edges.
public enum VentHighlightBadgeLayout {
    /// The circle that is drawn, in points.
    public static let drawnDiameter: Float = 28
    /// The area a finger can hit, in points.
    public static let hitDiameter: Float = 44

    public struct SafeArea: Equatable, Sendable {
        public var minimum: SIMD2<Float>
        public var maximum: SIMD2<Float>

        public init(minimum: SIMD2<Float>, maximum: SIMD2<Float>) {
            self.minimum = minimum
            self.maximum = maximum
        }
    }

    /// The corner farthest up and to the right on screen (largest x minus y), whichever way the
    /// corners wind, then clamped.
    public static func center(of highlight: VentHighlight, in safeArea: SafeArea) -> SIMD2<Float> {
        let corner = highlight.screenCorners.max { ($0.x - $0.y) < ($1.x - $1.y) } ?? highlight.center
        let half = hitDiameter / 2
        let low = safeArea.minimum + SIMD2(repeating: half)
        let high = simd_max(safeArea.maximum - SIMD2(repeating: half), low)
        return simd_clamp(corner, low, high)
    }
}
