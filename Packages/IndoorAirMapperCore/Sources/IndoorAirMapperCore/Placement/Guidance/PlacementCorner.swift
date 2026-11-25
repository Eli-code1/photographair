import Foundation
import simd

/// Audit PLACE-10: a spot is in a corner when two walls within `cornerWithinMeters` of it meet at an angle. Two walls
/// that face each other across a narrow room are no corner, and the inner corner of an L shaped room, where two scanned
/// walls meet, is one.
enum PlacementCorner {
    /// Walls closer than this to parallel are not a corner.
    static let minimumAngleDegrees: Float = 30

    /// `directions`: the directions, seen from above, of the walls (or floor outline edges) near the spot.
    static func isCorner(_ directions: [SIMD2<Float>]) -> Bool {
        let units = directions.compactMap { simd_length($0) > .ulpOfOne ? simd_normalize($0) : nil }
        let parallel = cos(minimumAngleDegrees * .pi / 180)
        for (index, a) in units.enumerated() {
            for b in units.dropFirst(index + 1) where abs(simd_dot(a, b)) < parallel { return true }
        }
        return false
    }

    /// The direction of a wall's foot seen from above (its two lowest corners), nil for a wall without one.
    static func footDirection(of corners: [SIMD3<Float>]) -> SIMD2<Float>? {
        let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
        guard foot.count == 2, simd_distance(foot[0], foot[1]) > 0.01 else { return nil }
        return foot[1] - foot[0]
    }
}
