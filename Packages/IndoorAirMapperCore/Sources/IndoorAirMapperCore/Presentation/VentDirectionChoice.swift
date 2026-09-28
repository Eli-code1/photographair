import Foundation

/// The surface a vent sits on, as far as the choice of air direction is concerned.
public enum VentMountSurface: String, Sendable, CaseIterable {
    case ceiling, wall, floor
}

/// The plain choices for the way a vent blows. Which ones are offered depends on the surface.
public enum VentDirectionChoice: String, Sendable, CaseIterable {
    case straightDown, toAllSides, toTwoSides, toOneSide
    case straightOut, outAndDown, outAndUp, alongWallLeft, alongWallRight
    case straightUp, upAndToOneSide
    case notSure

    public static func choices(for surface: VentMountSurface) -> [VentDirectionChoice] {
        switch surface {
        case .ceiling: return [.straightDown, .toAllSides, .toTwoSides, .toOneSide, .notSure]
        case .wall: return [.straightOut, .outAndDown, .outAndUp, .alongWallLeft, .alongWallRight, .notSure]
        case .floor: return [.straightUp, .upAndToOneSide, .notSure]
        }
    }

    public var title: String {
        switch self {
        case .straightDown: return "Straight down"
        case .toAllSides: return "To all sides"
        case .toTwoSides: return "To two sides"
        case .toOneSide: return "To one side"
        case .straightOut: return "Straight out"
        case .outAndDown: return "Out and down"
        case .outAndUp: return "Out and up"
        case .alongWallLeft: return "Along the wall to the left"
        case .alongWallRight: return "Along the wall to the right"
        case .straightUp: return "Straight up"
        case .upAndToOneSide: return "Up and to one side"
        case .notSure: return "Not sure"
        }
    }

    /// Choices that need a second step on the dial: which side.
    public var needsSide: Bool {
        self == .toOneSide || self == .toTwoSides || self == .upAndToOneSide
    }
}

/// The eight positions of the side dial, clockwise from the top.
public enum VentDialPosition: Int, Sendable, CaseIterable {
    case top, topRight, right, bottomRight, bottom, bottomLeft, left, topLeft

    public var title: String {
        switch self {
        case .top: return "Top"
        case .topRight: return "Top right"
        case .right: return "Right"
        case .bottomRight: return "Bottom right"
        case .bottom: return "Bottom"
        case .bottomLeft: return "Bottom left"
        case .left: return "Left"
        case .topLeft: return "Top left"
        }
    }

    /// Where the position sits on the dial: x to the right, y to the top, unit length.
    public var dialPoint: SIMD2<Float> {
        let angle = Float(rawValue) * .pi / 4
        return SIMD2(sin(angle), cos(angle))
    }

    /// The position nearest to a point on the dial (x right, y top). Nil for the center.
    public static func nearest(to point: SIMD2<Float>) -> VentDialPosition? {
        guard point.x.isFinite, point.y.isFinite, point.x * point.x + point.y * point.y > 1e-6 else { return nil }
        var angle = atan2(point.x, point.y)
        if angle < 0 { angle += 2 * .pi }
        let index = Int((angle / (.pi / 4)).rounded()) % 8
        return VentDialPosition(rawValue: index)
    }
}

/// What the direction control shows as selected: one of the choices (with a side for the ones
/// that need it), or "Custom" for stored values that fit no choice.
public enum VentDirectionSelection: Equatable, Sendable {
    case choice(VentDirectionChoice, side: VentDialPosition?)
    case custom

    public var title: String {
        switch self {
        case .choice(let choice, _): return choice.title
        case .custom: return "Custom"
        }
    }
}
