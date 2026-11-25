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
    /// Task 60: the trained detector saw it at least this many times, with a best confidence of
    /// at least `minimumDetectorConfidence`; then it is likely whatever its sightings. The
    /// controller's numbers (2026-10-11) from the spike, not a measurement: at 0.5 the detector gave
    /// 0.27 false boxes per held-out picture, and two boxes of one spot are rarer by far.
    public static let minimumDetectorSightings = 2
    public static let minimumDetectorConfidence = 0.6
    /// Task 67: the look a likely candidate has at least, when a look exists. The controller's
    /// number (2026-10-11) from review C: in the owner's rooms every confirmed vent had a look of
    /// 0.85 or more and the spike-real vent crops 0.57 or more; the round ceiling thing (0.45) and
    /// the drum pedals (0.16) were outlined. The sure rule's number.
    public static let minimumLook = 0.5
    /// Task 77: a look from `HVACDetectorSettings.minimumLookForPoints` up to `minimumLook` is a
    /// middling look. It passes when the trained detector is sure: a best confidence of at least
    /// `middlingLookMinimumDetectorConfidence` and at least `middlingLookMinimumDetectorSightings`
    /// detector sightings. The case: a plain two-panel return grille above a TV, tracked 188 times,
    /// seen by the detector 23 times at 0.95, with a look of 0.35, was never outlined. The detector
    /// alone is not trusted (a wooden floor was read as a vent at 0.99, 60 times, with a look of
    /// 0.08), so under the points gate nothing changes. Not numbers fitted to any rooms.
    public static let middlingLookMinimumDetectorConfidence = 0.9
    public static let middlingLookMinimumDetectorSightings = 10
    /// Task 85 (Eli's scan with build 96, 2026-11-24: a poster and a framed picture outlined, the vent model never saw
    /// either): without a look, the vent model has to have seen a candidate at least this many times before it is
    /// outlined during the scan. The look did this job until build 88; nothing had taken its place. Two, the number
    /// `minimumDetectorSightings` already uses: one box can be a passing mistake, two of one spot are rarer by far.
    public static let minimumModelSightingsForOutline = 2
}

/// Task 58: which candidates get a dashed outline during the scan, next to the sure ones of task
/// 56. The outline grows clearer with the sightings: that is the only sign on the scan screen that
/// the app is seeing the thing, with no word and no number.
public enum HVACLikelyCandidateRule {
    /// Medium or higher, and seen `minimumSightings` times, or (task 60) seen by the detector as
    /// `detectorSaysLikely` says, whatever the sightings. Task 67: with a look, a look of at least
    /// `minimumLook`; without one (or one that is not a number), task 85: the vent model's sightings.
    public static func isLikely(_ candidate: HVACCandidate, level: HVACConfidenceLevel) -> Bool {
        guard level == .medium || level == .high, looksLikeEnough(candidate) else { return false }
        return candidate.observationCount >= HVACLikelyCandidateConstants.minimumSightings || detectorSaysLikely(candidate)
    }

    /// Task 67: no look, or a look of at least `minimumLook`. Task 77: or a middling look (at least
    /// `HVACDetectorSettings.minimumLookForPoints`) when the detector is sure of the candidate.
    /// The sure rule uses this too.
    static func looksLikeEnough(_ candidate: HVACCandidate) -> Bool {
        guard let look = candidate.ventLook, look.isFinite else { return modelAgrees(candidate) }
        if look >= HVACLikelyCandidateConstants.minimumLook { return true }
        guard look >= HVACDetectorSettings.minimumLookForPoints,
              let confidence = candidate.detectorConfidence, confidence.isFinite else { return false }
        return confidence >= HVACLikelyCandidateConstants.middlingLookMinimumDetectorConfidence
            && candidate.seenByDetector >= HVACLikelyCandidateConstants.middlingLookMinimumDetectorSightings
    }

    /// Task 85: the vent model saw the candidate at least `minimumModelSightingsForOutline` times (its boxes are taken
    /// only at its cutoff, `HVACDetectorSettings.minimumConfidence`). Apple's rectangle search alone outlines nothing.
    /// With the vent model switched off (Settings > Diagnostics, Developer) nothing new is outlined during the scan;
    /// the list after the scan is unchanged either way.
    /// Audit PIPE-9: when the vent model failed to load, the rectangle search outlines alone, as before build 96.
    static func modelAgrees(_ candidate: HVACCandidate) -> Bool {
        HVACVentModelAvailability.hasFailedToLoad || candidate.seenByDetector >= HVACLikelyCandidateConstants.minimumModelSightingsForOutline
    }

    /// Task 60: the detector saw it at least `minimumDetectorSightings` times with a best
    /// confidence of `minimumDetectorConfidence` or more. Task 67: and, when a look exists, a look of
    /// at least `minimumLook`.
    public static func detectorSaysLikely(_ candidate: HVACCandidate) -> Bool {
        guard let confidence = candidate.detectorConfidence, confidence.isFinite, looksLikeEnough(candidate) else { return false }
        return candidate.seenByDetector >= HVACLikelyCandidateConstants.minimumDetectorSightings
            && confidence >= HVACLikelyCandidateConstants.minimumDetectorConfidence
    }

    /// Task 60: the tracked candidates that are not stable yet but that the detector says are
    /// likely, in their order. The scan's outlines take them next to the stable ones, which alone
    /// are offered after the scan as before; the score still decides whether they are drawn.
    public static func earlyDetectorCandidates(_ tracked: [HVACCandidate]) -> [HVACCandidate] {
        tracked.filter { $0.status != .stable && detectorSaysLikely($0) }
    }

    /// From `faintestOpacity` at `minimumSightings` to 1 at `fullOpacitySightings`, in a straight line.
    public static func opacity(sightings: Int) -> Double {
        let low = Double(HVACLikelyCandidateConstants.minimumSightings)
        let high = Double(HVACLikelyCandidateConstants.fullOpacitySightings)
        let share = min(max((Double(sightings) - low) / (high - low), 0), 1)
        return HVACLikelyCandidateConstants.faintestOpacity + (1 - HVACLikelyCandidateConstants.faintestOpacity) * share
    }
}

/// Task 60: the self tests' lines about the detector. `scanOverlay`: of the candidates outlined in a
/// run, how many the detector saw (at least once) and how many only the rectangle search saw.
/// `hvac`: the detector's points given to the room's candidates.
public enum HVACOutlineSources {
    public static func line(label: String, outlined: [HVACCandidate]) -> String {
        let detector = outlined.filter { $0.seenByDetector > 0 }.count
        return "scanOverlay overlay=\(label) outlinedBySource detector=\(detector) rectanglesOnly=\(outlined.count - detector)"
    }

    public static func detectorPointsLine(candidates: [HVACCandidate], context: RoomSpatialContext, scorer: HVACCandidateScorer = HVACCandidateScorer()) -> String {
        let points = candidates.map { scorer.score($0, context: context).components["ventDetector"] ?? 0 }
        return "hvac detectorPoints candidates=\(candidates.count) seenByDetector=\(candidates.filter { $0.seenByDetector > 0 }.count) "
            + "given=\(points.filter { $0 > 0 }.count) total=\(points.reduce(0, +)) max=\(points.max() ?? 0)"
    }
}
