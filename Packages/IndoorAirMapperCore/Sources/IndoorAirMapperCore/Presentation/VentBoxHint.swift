import Foundation
import simd

/// Task b107, ruling 1. The owner (2026-11-18): "consider providing better tutorials for what a
/// dashed box around an object [means] ... the first time there is a box, have an arrow pointing
/// toward [it] ... Something that's concise." The words of the callout, in one place.
public enum VentBoxHintText {
    public static let text = "Boxes show possible vents. Tap one if it's a vent."
}

/// Task b107, ruling 1: whether the callout beside the first box of a scan shows. It waits for the
/// first box drawn and points at it (at the next one drawn when that box leaves the screen). It
/// goes when the person taps any box or its X, or `seconds` after it first showed, and never shows
/// again on this iPad: the app stores `storedKey` as soon as `remembersShown` turns true.
public struct VentBoxHint: Equatable, Sendable {
    /// How long it stays once it is on the screen.
    public static let seconds: Double = 8
    /// The stored flag (UserDefaults) that it was seen on this iPad.
    public static let storedKey = "ventBoxHintShown"
    /// UI tests (debug builds): forgets the stored flag at launch, so the hint shows again.
    public static let resetArgument = "-resetVentBoxHint"

    /// Gone for good: tapped away, timed out, or seen on this iPad before.
    public private(set) var isOver: Bool
    /// The box it points at now; nil while no box is drawn.
    public private(set) var anchorID: UUID?
    private var hasAppeared = false
    private var wasTouched = false

    public init(shownBefore: Bool) {
        isOver = shownBefore
    }

    /// True while the callout should be drawn beside `anchorID`.
    public var shows: Bool { !isOver && anchorID != nil }

    /// True once it was on the screen, or a box was tapped (whoever tapped one knows what it is).
    /// The app stores the flag then.
    public var remembersShown: Bool { hasAppeared || wasTouched }

    /// Each time the boxes drawn change. It stays with the box it points at while that box is drawn.
    public mutating func update(drawn: [UUID]) {
        guard !isOver else {
            anchorID = nil
            return
        }
        if let anchorID, drawn.contains(anchorID) { return }
        anchorID = drawn.first
    }

    /// The callout came on the screen. True the first time only: the clock of `seconds` starts.
    public mutating func appeared() -> Bool {
        guard !isOver, !hasAppeared else { return false }
        hasAppeared = true
        return true
    }

    /// A tap on any box or its X.
    public mutating func outlineTouched() {
        wasTouched = true
        end()
    }

    /// `seconds` after it first appeared.
    public mutating func timeUp() {
        end()
    }

    private mutating func end() {
        isOver = true
        anchorID = nil
    }
}

/// Task b107, ruling 1: where the callout sits. Beside the box it points at (under it first, then
/// above, right, left), with a small arrow whose tip stops just short of the box, the whole
/// callout inside the safe area, never over the box, its X, or the screen's own bars. Other boxes
/// are kept clear too while there is room. Nil when it cannot fit anywhere without covering the
/// box (a big box on an iPhone): no callout that refresh. It follows the box as the camera moves,
/// since the view asks again with the box's corners of each refresh.
public enum VentBoxHintLayout {
    public typealias ScreenRect = VentHighlightBadgeLayout.ScreenRect

    /// The callout's box, in points, without its arrow.
    public static let width: Float = 250
    public static let height: Float = 64
    public static let cornerRadius: Float = 14
    /// From the callout's edge to the arrow's tip.
    public static let arrowLength: Float = 10
    public static let arrowHalfWidth: Float = 9
    /// Between the arrow's tip and the box.
    public static let gap: Float = 4

    /// Which side of the box the callout sits on.
    public enum Side: String, CaseIterable, Sendable {
        case below, above, right, left
    }

    public struct Placement: Equatable, Sendable {
        public var side: Side
        /// The callout's box, without its arrow.
        public var rect: ScreenRect
        /// Where the arrow points, just off the box.
        public var arrowTip: SIMD2<Float>
        public var center: SIMD2<Float> { (rect.minimum + rect.maximum) / 2 }
    }

    public static func place(
        outline corners: [SIMD2<Float>],
        badgeCenter: SIMD2<Float>?,
        in safe: ScreenRect,
        keptClear: [ScreenRect] = [],
        otherOutlines: [ScreenRect] = []
    ) -> Placement? {
        guard !corners.isEmpty else { return nil }
        let box = ScreenRect(
            minimum: corners.reduce(SIMD2(Float.infinity, .infinity), simd_min),
            maximum: corners.reduce(SIMD2(-Float.infinity, -.infinity), simd_max)
        )
        var mustAvoid = [box] + keptClear
        if let badgeCenter {
            let half = VentHighlightBadgeLayout.hitDiameter / 2
            mustAvoid.append(ScreenRect(minimum: badgeCenter - SIMD2(repeating: half), maximum: badgeCenter + SIMD2(repeating: half)))
        }
        for avoid in [mustAvoid + otherOutlines, mustAvoid] {
            for side in Side.allCases {
                for slide in Slide.allCases {
                    if let placement = candidate(side, slide, box: box, safe: safe), !avoid.contains(where: { $0.meets(placement.footprint) }) {
                        return placement.placement
                    }
                }
            }
        }
        return nil
    }

    /// Along its side the callout is centered on the box first; when that meets the X (or a bar), it
    /// slides so the arrow sits at its one end, then at its other end.
    private enum Slide: CaseIterable {
        case centered, arrowAtEnd, arrowAtStart

        func start(middle: Float, length: Float, inset: Float) -> Float {
            switch self {
            case .centered: return middle - length / 2
            case .arrowAtEnd: return middle + inset - length
            case .arrowAtStart: return middle - inset
            }
        }
    }

    /// One side: the callout and the area its arrow takes, or nil when it leaves the safe area or
    /// its arrow cannot point into the box.
    private static func candidate(_ side: Side, _ slide: Slide, box: ScreenRect, safe: ScreenRect) -> (placement: Placement, footprint: ScreenRect)? {
        let size = SIMD2(width, height)
        let middle = (box.minimum + box.maximum) / 2
        let inset = cornerRadius + arrowHalfWidth
        let minimum: SIMD2<Float>
        let tip: SIMD2<Float>
        switch side {
        case .below, .above:
            let x = clamp(slide.start(middle: middle.x, length: width, inset: inset), safe.minimum.x, safe.maximum.x - width)
            let tipY = side == .below ? box.maximum.y + gap : box.minimum.y - gap
            let y = side == .below ? tipY + arrowLength : tipY - arrowLength - height
            minimum = SIMD2(x, y)
            let arrowX = clamp(middle.x, x + inset, x + width - inset)
            guard arrowX >= box.minimum.x, arrowX <= box.maximum.x else { return nil }
            tip = SIMD2(arrowX, tipY)
        case .right, .left:
            let y = clamp(slide.start(middle: middle.y, length: height, inset: inset), safe.minimum.y, safe.maximum.y - height)
            let tipX = side == .right ? box.maximum.x + gap : box.minimum.x - gap
            let x = side == .right ? tipX + arrowLength : tipX - arrowLength - width
            minimum = SIMD2(x, y)
            let arrowY = clamp(middle.y, y + inset, y + height - inset)
            guard arrowY >= box.minimum.y, arrowY <= box.maximum.y else { return nil }
            tip = SIMD2(tipX, arrowY)
        }
        let rect = ScreenRect(minimum: minimum, maximum: minimum + size)
        guard rect.minimum.x >= safe.minimum.x, rect.minimum.y >= safe.minimum.y,
              rect.maximum.x <= safe.maximum.x, rect.maximum.y <= safe.maximum.y else { return nil }
        let footprint = ScreenRect(minimum: simd_min(rect.minimum, tip), maximum: simd_max(rect.maximum, tip))
        return (Placement(side: side, rect: rect, arrowTip: tip), footprint)
    }

    private static func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        high < low ? low : min(max(value, low), high)
    }
}
