import Foundation

public extension HVACConfidenceLevel {
    /// The one mapping from a heuristic score (0...100) to the level shown to people and written
    /// to exports. The score itself is never shown, because it is not a probability (spec §31).
    init(score: Int) {
        if score >= HVACDetectionConstants.highConfidenceMinimumScore {
            self = .high
        } else if score >= HVACDetectionConstants.mediumConfidenceMinimumScore {
            self = .medium
        } else {
            self = .low
        }
    }
}
