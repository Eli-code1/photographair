import Foundation

/// Task 56: the numbers of a candidate the app is sure of. The controller's choice from the
/// owner's rooms of 2026-10-10 (the floor register of "Test" was seen 36 times with a look of
/// 1.0; the pictures there had a look of 0.0), not a measurement.
public enum HVACSureCandidateConstants {
    /// With a look of MobileCLIP (task 52), at least this many sightings.
    public static let minimumSightingsWithLook = 8
    /// The look a sure candidate has at least.
    public static let minimumLook = 0.5
    /// Without a look the sightings have to say more. Task b104: every new candidate from build 88
    /// on, since the app no longer makes a look.
    public static let minimumSightingsWithoutLook = 12
}

/// Task 56: which candidates are outlined over RoomPlan's view during the scan. Only those the
/// app is sure of, so the scan screen stays calm: high confidence, seen often, and looking like a
/// vent when a look exists. Nothing is removed by this rule: the list after the scan is unchanged.
public enum HVACSureCandidateRule {
    public static func isSure(_ candidate: HVACCandidate, level: HVACConfidenceLevel) -> Bool {
        guard level == .high else { return false }
        if let look = candidate.ventLook, look.isFinite {
            // Task 77: the look is enough when it is 0.5 or more, or middling with a sure detector.
            return candidate.observationCount >= HVACSureCandidateConstants.minimumSightingsWithLook
                && HVACLikelyCandidateRule.looksLikeEnough(candidate)
        }
        // Task 85: and the vent model saw it (Apple's rectangle search alone outlined a poster).
        return candidate.observationCount >= HVACSureCandidateConstants.minimumSightingsWithoutLook
            && HVACLikelyCandidateRule.modelAgrees(candidate)
    }

    /// The sure ones among `candidates`, in their order, scored with what is known of the room.
    /// During a first scan the floor and ceiling are not known yet, so the location gives no points.
    public static func sure(
        _ candidates: [HVACCandidate],
        context: RoomSpatialContext,
        scorer: HVACCandidateScorer = HVACCandidateScorer()
    ) -> [HVACCandidate] {
        candidates.filter { isSure($0, level: scorer.score($0, context: context).level) }
    }
}
