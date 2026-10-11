import Foundation

/// Points given by degree: none at `none`, all at `all`, straight in between and held outside.
/// `all` may lie below `none` (a distance: nearer gives more). Task 55 (review B, minor 12): one
/// ramp for the grille, the colors, the tile, the picture's labels, and the likeness.
enum HVACPointsByDegree {
    static func points(_ value: Double, none: Double, all: Double, points: Int) -> Int {
        guard value.isFinite, none != all else { return 0 }
        let share = min(max((value - none) / (all - none), 0), 1)
        return Int((share * Double(points)).rounded())
    }
}
