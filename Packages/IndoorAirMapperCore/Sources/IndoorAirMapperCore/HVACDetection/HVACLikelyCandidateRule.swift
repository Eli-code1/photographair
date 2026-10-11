import Foundation

/// Task 58: the numbers of a candidate that is likely a vent. The controller's choice
/// (2026-10-11), not a measurement.
public enum HVACLikelyCandidateConstants {
    /// The confidence a likely candidate has at least.
    public static let minimumLevel = HVACConfidenceLevel.medium
    /// Seen at least this many times.
    public static let minimumSightings = 4
    /// The opacity of the dashed outline at `minimumSightings`.
    public static let faintestOpacity = 0.5
    /// From this many sightings on the outline is fully drawn: the sure rule's number.
    public static let fullOpacitySightings = HVACSureCandidateConstants.minimumSightingsWithLook
}

/// Task 58: which candidates get a dashed outline during the scan, next to the sure ones of task
/// 56. The outline grows clearer with the sightings: that is the only sign on the scan screen that
/// the app is seeing the thing, with no word and no number.
public enum HVACLikelyCandidateRule {
    public static func isLikely(_ candidate: HVACCandidate, level: HVACConfidenceLevel) -> Bool {
        guard level == .medium || level == .high else { return false }
        return candidate.observationCount >= HVACLikelyCandidateConstants.minimumSightings
    }

    /// From `faintestOpacity` at `minimumSightings` to 1 at `fullOpacitySightings`, in a straight line.
    public static func opacity(sightings: Int) -> Double {
        let low = Double(HVACLikelyCandidateConstants.minimumSightings)
        let high = Double(HVACLikelyCandidateConstants.fullOpacitySightings)
        let share = min(max((Double(sightings) - low) / (high - low), 0), 1)
        return HVACLikelyCandidateConstants.faintestOpacity + (1 - HVACLikelyCandidateConstants.faintestOpacity) * share
    }
}
