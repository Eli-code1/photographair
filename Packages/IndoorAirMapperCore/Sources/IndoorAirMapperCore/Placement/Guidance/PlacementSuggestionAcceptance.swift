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
    /// A placed facing this close to the suggested one counts as kept (half a degree).
    public static let facingToleranceRadians: Float = 0.5 * .pi / 180

    /// `placedYawRadians` is the facing the sampler is saved with, nil when it has none. The
    /// facing of an accepted suggestion is recorded as suggested, or as turned by the user.
    public static func provenance(
        placedIntakeAt position: SIMD3<Float>,
        placedYawRadians: Float? = nil,
        accepted suggestion: PlacementGuidanceSuggestion?,
        from result: PlacementGuidanceResult?,
        otherwise: AnnotationProvenance
    ) -> AnnotationProvenance {
        guard let suggestion, let result, SpatialMath.isFinite(position),
              simd_distance(position, suggestion.intakePosition.simd) <= maximumAdjustmentMeters else { return otherwise }
        // Audit REV-15: placed as it really was (a tap on the room model), with the suggestion's record added; not "typed in".
        var accepted = otherwise
        accepted.suggestion = PlacementGuidanceAdvisor.provenance(accepting: suggestion, from: result).suggestion
        // Review of task 96, L7: the nudge it was placed with counts toward the 10 cm of every later move.
        accepted.suggestion?.offsetFromSuggestedSpot = CodableVector3(position - suggestion.intakePosition.simd)
        if let suggested = suggestion.facingYawRadians, let placed = placedYawRadians, placed.isFinite {
            accepted.facing = abs(PlacementFacing.normalized(placed - suggested)) <= facingToleranceRadians ? .suggested : .suggestedThenTurnedByUser
        } else {
            accepted.facing = otherwise.facing
        }
        return accepted
    }
}
