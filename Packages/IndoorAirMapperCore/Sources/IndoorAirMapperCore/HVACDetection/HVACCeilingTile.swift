import Foundation
import simd

/// Task 41, point 6: a tile of a suspended ceiling is not the vent in it. In the owner's office the
/// rectangle search found the white tiles around a slot diffuser, not the slot.
public enum HVACCeilingTile {
    /// THE CONTROLLER'S CHOICE from the usual sizes of ceiling tiles (600 mm and 2 feet), not
    /// measured: the shorter side 0.55 to 0.65 m, the longer side 0.55 to 0.65 m or 1.15 to 1.25 m.
    public static let shorterSideMeters: ClosedRange<Float> = 0.55...0.65
    public static let longerSideMeters: [ClosedRange<Float>] = [0.55...0.65, 1.15...1.25]
    /// THE CONTROLLER'S CHOICE: an eggcrate return or a square diffuser of the size of a tile is
    /// real. From this grille score on a tile loses nothing.
    public static let exemptGrilleScore: Double = 0.5
    /// A tile without a grille loses these points, all of them at a grille score of 0.2 or less (or
    /// none known), none at `exemptGrilleScore`, straight in between. Mine, not the controller's: a
    /// tile gets every point a ceiling vent gets (about 80 to 90), and 50 puts even a tile seen 30
    /// times at 40, which is low and under "Less likely". It is never removed.
    public static let points = 50
    public static let grilleScoreForAllPoints: Double = 0.2
    /// A smaller candidate lies inside a tile when its rectangle lies within the tile's, give or take
    /// `nestingToleranceMeters` (as in task 36), and its center is this near to the tile's plane.
    public static let planeToleranceMeters: Float = 0.05

    public static func hasTileSides(_ candidate: HVACCandidate) -> Bool {
        let shorter = min(candidate.widthMeters, candidate.heightMeters)
        let longer = max(candidate.widthMeters, candidate.heightMeters)
        return shorterSideMeters.contains(shorter) && longerSideMeters.contains { $0.contains(longer) }
    }

    /// The points a candidate of the ceiling loses as a tile. 0 when it has not the sides of a tile.
    public static func points(_ candidate: HVACCandidate) -> Int {
        guard hasTileSides(candidate) else { return 0 }
        let grille = candidate.meanGrilleScore.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let share = min(max((exemptGrilleScore - grille) / (exemptGrilleScore - grilleScoreForAllPoints), 0), 1)
        return Int((share * Double(points)).rounded())
    }

    /// Whether `inner`, smaller than `tile`, lies inside it in its plane. Without a direction the
    /// tile is only trusted as far as the circle inside it, and the inner one counts with its
    /// largest reach.
    public static func contains(_ tile: HVACCandidate, _ inner: HVACCandidate) -> Bool {
        guard inner.id != tile.id, inner.widthMeters * inner.heightMeters < tile.widthMeters * tile.heightMeters,
              simd_length(tile.normal.simd) > .ulpOfOne else { return false }
        let normal = simd_normalize(tile.normal.simd)
        let offset = inner.center.simd - tile.center.simd
        guard abs(simd_dot(offset, normal)) <= planeToleranceMeters else { return false }
        let tolerance = HVACDetectionConstants.nestingToleranceMeters
        guard let tileAxes = axes(of: tile) else {
            let reach = simd_length(offset - normal * simd_dot(offset, normal)) + max(inner.widthMeters, inner.heightMeters) / 2
            return reach <= min(tile.widthMeters, tile.heightMeters) / 2 + tolerance
        }
        let innerAxes = axes(of: inner)
        for (axis, half) in [(tileAxes.width, tile.widthMeters / 2), (tileAxes.height, tile.heightMeters / 2)] {
            let reach: Float
            if let innerAxes {
                reach = abs(simd_dot(innerAxes.width, axis)) * inner.widthMeters / 2 + abs(simd_dot(innerAxes.height, axis)) * inner.heightMeters / 2
            } else {
                reach = max(inner.widthMeters, inner.heightMeters) / 2
            }
            if abs(simd_dot(offset, axis)) + reach > half + tolerance { return false }
        }
        return true
    }

    private static func axes(of candidate: HVACCandidate) -> (width: SIMD3<Float>, height: SIMD3<Float>)? {
        guard let direction = candidate.widthDirection?.simd, simd_length(direction) > .ulpOfOne,
              simd_length(candidate.normal.simd) > .ulpOfOne else { return nil }
        let width = simd_normalize(direction)
        let height = simd_cross(simd_normalize(candidate.normal.simd), width)
        guard simd_length(height) > .ulpOfOne else { return nil }
        return (width, simd_normalize(height))
    }
}
