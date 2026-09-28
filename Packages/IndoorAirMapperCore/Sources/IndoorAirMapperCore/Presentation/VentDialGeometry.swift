import Foundation
import simd

/// The layout of the side dial in points, with the dial's center at the origin, x to the right
/// and y to the top. Kept here so the rule "a label never covers a position or a wall line" is
/// tested, not only looked at.
public enum VentDialGeometry {
    /// Distance of the eight positions from the center.
    public static let radius: Float = 75
    /// The drawn dot of a position.
    public static let positionDotRadius: Float = 11
    /// Half the side of a position's tap area (44 by 44 points).
    public static let positionHitHalfSide: Float = 22
    /// Where a wall's line is drawn, across the direction of the wall.
    public static let wallDistance: Float = radius + 16
    public static let wallHalfLength: Float = 34
    public static let wallLineWidth: Float = 3
    /// Space between a label and whatever is nearest to it.
    public static let labelGap: Float = 6
    /// A label lies wholly beyond this distance along its direction. Beyond the wall line, and
    /// beyond the farthest corner of any position's tap area along any direction (a diagonal
    /// direction reaches a corner at radius plus the half side times the square root of two).
    public static let labelClearance: Float = {
        let beyondWall: Float = wallDistance + wallLineWidth / 2
        let diagonalHalf: Float = positionHitHalfSide * Float(2).squareRoot()
        let beyondPositions: Float = radius + diagonalHalf
        return max(beyondWall, beyondPositions) + labelGap
    }()
    /// A label is never squeezed narrower than this; it wraps onto more lines instead.
    public static let labelMinimumWidth: Float = 60
    /// The square that holds the circle, the positions, and the wall lines.
    public static let coreSide: Float = 2 * (wallDistance + wallLineWidth)

    /// The start and end of the wall line for a wall toward `direction` (unit).
    public static func wallLine(direction: SIMD2<Float>) -> (SIMD2<Float>, SIMD2<Float>) {
        let middle = direction * wallDistance
        let across = SIMD2<Float>(direction.y, -direction.x) * wallHalfLength
        return (middle + across, middle - across)
    }

    /// The center of a label of `labelSize` for a wall toward `direction` (unit): the nearest
    /// edge of the label, seen along the direction, sits at `labelClearance`, so the whole label
    /// lies beyond the wall line and the positions whatever its size.
    public static func labelCenter(direction: SIMD2<Float>, labelSize: SIMD2<Float>) -> SIMD2<Float> {
        let halfExtent = (abs(direction.x) * labelSize.x + abs(direction.y) * labelSize.y) / 2
        return direction * (labelClearance + halfExtent)
    }

    /// How wide a label may be. A label above or below the dial may use the whole width; one to
    /// the side only what is left beside the dial.
    public static func labelMaximumWidth(direction: SIMD2<Float>, availableWidth: Float) -> Float {
        guard abs(direction.x) > 1e-3 else { return availableWidth }
        let beside = availableWidth / 2 - labelClearance * abs(direction.x)
        return max(labelMinimumWidth, beside / abs(direction.x))
    }
}
