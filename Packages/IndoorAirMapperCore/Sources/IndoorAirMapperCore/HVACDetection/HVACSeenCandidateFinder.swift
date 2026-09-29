import Foundation
import simd

/// Task 36, section 5: a vent added by hand finds what the app saw there, shown or not. Task 37
/// builds the measuring on `candidate(near:among:)`.
public enum HVACSeenCandidateFinder {
    /// The candidate nearest to `position` within `seenCandidateSearchRadiusMeters`, of any status,
    /// or nil. One of a vent's size (the size rule of `HVACCandidateSelection`) comes before a
    /// nearer one that is too small: that is a part of the vent, and its size would be wrong.
    public static func candidate(near position: SIMD3<Float>, among candidates: [HVACCandidate]) -> HVACCandidate? {
        guard SpatialMath.isFinite(position) else { return nil }
        var near: [(candidate: HVACCandidate, distance: Float)] = []
        for candidate in candidates {
            let distance = simd_distance(candidate.center.simd, position)
            if distance.isFinite, distance <= HVACDetectionConstants.seenCandidateSearchRadiusMeters {
                near.append((candidate, distance))
            }
        }
        near.sort { first, second in
            if first.distance != second.distance { return first.distance < second.distance }
            return first.candidate.observationCount > second.candidate.observationCount
        }
        return near.first(where: { hasAVentsSize($0.candidate) })?.candidate ?? near.first?.candidate
    }

    /// The rectangle a vent gets when the user takes the app's size: where the user put it, in
    /// the plane the user's tap measured (the app's normal when the tap measured none), turned
    /// along the edge the app measured the width on. Nil when the pose cannot be built.
    public static func rectangle(of candidate: HVACCandidate, at position: SIMD3<Float>, surfaceNormal: SIMD3<Float>?) -> VentRectangle? {
        let normal = surfaceNormal ?? candidate.normal.simd
        guard let transform = try? SpatialTransform.planeAligned(center: position, normal: normal, widthDirection: candidate.widthDirection?.simd) else { return nil }
        return VentRectangle(center: position, transform: transform, widthMeters: Double(candidate.widthMeters), heightMeters: Double(candidate.heightMeters))
    }

    private static func hasAVentsSize(_ candidate: HVACCandidate) -> Bool {
        !HVACCandidateRoomRules.isTooSmall(candidate)
            && min(candidate.widthMeters, candidate.heightMeters) >= HVACDetectionConstants.minimumShorterSideMeters
    }
}
