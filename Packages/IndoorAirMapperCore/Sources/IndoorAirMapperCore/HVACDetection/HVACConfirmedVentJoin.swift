import Foundation
import simd

/// Task 65 (review C, Q3 fix 5): once a vent is confirmed or placed, the listed candidates within
/// `radiusMeters` of it, centre to centre, are the same vent seen again (the slider register's
/// second candidate lay 0.28 m from its saved vent, the wall-foot register's detector candidate
/// 0.05 m). Before, the tracker only kept future sightings away, so these stayed in the list next
/// to the saved vent. They are set aside as `joinedWithConfirmedVent`: not shown, and kept in
/// hvac-candidates.json with that reason (`HVACCandidateFileContents`).
public enum HVACConfirmedVentJoin {
    /// The tracker's radius for the spots of saved vents and rejections.
    public static let radiusMeters: Float = HVACDetectionConstants.rejectedSuppressionRadiusMeters

    /// In the order they came. Vents known only by their place join everything within the radius, as before.
    public static func split(_ candidates: [HVACCandidate], ventCenters: [SIMD3<Float>]) -> (kept: [HVACCandidate], joined: [HVACCandidate]) {
        split(candidates, spots: ventCenters.map { HVACResolvedSpot(center: $0) })
    }

    /// Bug hunt 3: only the candidates that are the same thing as a saved vent (`HVACResolvedSpot.isSameThing`).
    public static func split(_ candidates: [HVACCandidate], spots: [HVACResolvedSpot]) -> (kept: [HVACCandidate], joined: [HVACCandidate]) {
        guard !spots.isEmpty else { return (candidates, []) }
        var kept: [HVACCandidate] = []
        var joined: [HVACCandidate] = []
        for candidate in candidates {
            if spots.contains(where: { $0.isSameThing(as: candidate, within: radiusMeters) }) {
                joined.append(candidate)
            } else {
                kept.append(candidate)
            }
        }
        return (kept, joined)
    }
}
