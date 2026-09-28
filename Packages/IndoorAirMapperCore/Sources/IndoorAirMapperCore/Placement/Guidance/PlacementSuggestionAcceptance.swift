import Foundation
import simd

/// Whether a sampler placed after "Use This Spot" still counts as the app's suggestion. The person
/// may nudge the ghost a little, for example onto the exact edge of a table; moved farther than
/// `maximumAdjustmentMeters`, the spot is theirs, and the sampler gets the normal provenance of its
/// placement instead of the suggestion's.
public enum PlacementSuggestionAcceptance {
    /// Measured between intakes, in any direction, so raising or lowering counts as moving too.
    public static let maximumAdjustmentMeters: Float = 0.10

    /// `otherwise` is the provenance the placement would have without a suggestion.
    public static func provenance(
        placedIntakeAt position: SIMD3<Float>,
        accepted suggestion: PlacementGuidanceSuggestion?,
        from result: PlacementGuidanceResult?,
        otherwise: AnnotationProvenance
    ) -> AnnotationProvenance {
        guard let suggestion, let result, SpatialMath.isFinite(position),
              simd_distance(position, suggestion.intakePosition.simd) <= maximumAdjustmentMeters else { return otherwise }
        return PlacementGuidanceAdvisor.provenance(accepting: suggestion, from: result)
    }
}
