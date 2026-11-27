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
/// view's safe area with its whole hit area. Task 58 fix 1: it never meets the screen's own
/// controls. When the hit area at the top right meets one of the kept clear rectangles, the other
/// corners are tried in order (top left, bottom right, bottom left); when none is free, the outline
/// has no badge this refresh (the outline still shows, and a tap inside still marks it).
public enum VentHighlightBadgeLayout {
    /// The circle that is drawn, in points.
    public static let drawnDiameter: Float = 28
    /// The area a finger can hit, in points: the side of the square around the badge (`hitArea`).
    public static let hitDiameter: Float = 44

    /// Task 121: the square a finger can hit, around the badge's center. The view takes taps in all of it, and the
    /// safe area, the kept clear bars and the first-box hint keep all of it clear.
    public static func hitArea(around center: SIMD2<Float>) -> ScreenRect {
        let half = SIMD2<Float>(repeating: hitDiameter / 2)
        return ScreenRect(minimum: center - half, maximum: center + half)
    }

    /// A rectangle in the view's points.
    public struct ScreenRect: Equatable, Sendable {
        public var minimum: SIMD2<Float>
        public var maximum: SIMD2<Float>

        public init(minimum: SIMD2<Float>, maximum: SIMD2<Float>) {
            self.minimum = minimum
            self.maximum = maximum
        }

        /// True when the point is inside or on the edge.
        public func contains(_ point: SIMD2<Float>) -> Bool {
            point.x >= minimum.x && point.x <= maximum.x && point.y >= minimum.y && point.y <= maximum.y
        }

        /// True when the two overlap; touching edges do not.
        public func meets(_ other: ScreenRect) -> Bool {
            minimum.x < other.maximum.x && other.minimum.x < maximum.x
                && minimum.y < other.maximum.y && other.minimum.y < maximum.y
        }
    }

    public typealias SafeArea = ScreenRect

    /// The corners in the order they are tried, as they show on screen whichever way they wind:
    /// top right (largest x minus y), top left (smallest x plus y), bottom right (largest x plus y),
    /// bottom left (smallest x minus y).
    static func cornersInOrder(of highlight: VentHighlight) -> [SIMD2<Float>] {
        let corners = highlight.screenCorners
        guard !corners.isEmpty else { return [highlight.center] }
        let rules: [(SIMD2<Float>) -> Float] = [{ $0.x - $0.y }, { -($0.x + $0.y) }, { $0.x + $0.y }, { $0.y - $0.x }]
        return rules.compactMap { rule in corners.max { rule($0) < rule($1) } }
    }

    /// The badge's center, or nil when every corner meets a kept clear rectangle. A corner outside
    /// the safe area is first moved into it (as before), then checked.
    public static func center(of highlight: VentHighlight, in safeArea: SafeArea, keptClear: [ScreenRect] = []) -> SIMD2<Float>? {
        let half = hitDiameter / 2
        let low = safeArea.minimum + SIMD2(repeating: half)
        let high = simd_max(safeArea.maximum - SIMD2(repeating: half), low)
        for corner in cornersInOrder(of: highlight) {
            let spot = simd_clamp(corner, low, high)
            let area = hitArea(around: spot)
            if !keptClear.contains(where: { $0.meets(area) }) { return spot }
        }
        return nil
    }
}
