import Foundation
import simd

/// Turns four already-raycast corners (spec §29 step 3) into a single rectangle observation:
/// a plane fit, physical width and height, and how well the corners agree with being planar at
/// all. Vision only ever gives us four points; everything here is read off those four points,
/// nothing is assumed about the surface beyond what they show.
public enum WorldRectangleEstimator {
    /// Points closer together than this are treated as the same point rather than as a very
    /// thin sliver of a rectangle. RoomPlan/ARKit precision is roughly millimeter scale, so a
    /// micrometer-scale gap is never a real distinct corner.
    private static let duplicatePointEpsilonMeters: Float = 1e-6

    /// corners in order topLeft, topRight, bottomRight, bottomLeft. Returns nil for non-finite,
    /// collinear, or zero-size input rather than inventing a rectangle that was never really there
    /// (Review Focus 3: degenerate geometry must never crash and must never score high).
    public static func estimate(
        corners: [SIMD3<Float>],
        cameraPosition: SIMD3<Float>,
        visionConfidence: Float,
        grilleScore: Double?,
        timestamp: TimeInterval
    ) -> HVACWorldObservation? {
        guard corners.count == 4, corners.allSatisfy(isFinite) else { return nil }
        guard !hasDuplicatePoint(corners) else { return nil }

        // Width is the mean of the top and bottom edges, height the mean of the left and right
        // edges (brief: this is how the estimator reconciles a rectangle that projected slightly
        // trapezoidal because of perspective or raycast noise).
        let width = (simd_distance(corners[0], corners[1]) + simd_distance(corners[3], corners[2])) / 2
        let height = (simd_distance(corners[0], corners[3]) + simd_distance(corners[1], corners[2])) / 2
        guard width > duplicatePointEpsilonMeters, height > duplicatePointEpsilonMeters else { return nil }

        guard let normal = newellNormal(of: corners) else { return nil }

        let centroid = corners.reduce(SIMD3<Float>.zero, +) / 4
        let planeFitErrorMeters = corners
            .map { abs(simd_dot($0 - centroid, normal)) }
            .max() ?? 0

        // The corner winding order does not tell us which side of the plane the camera was on,
        // so the normal is oriented toward the camera rather than trusted as-is.
        let orientedNormal = simd_dot(normal, cameraPosition - centroid) < 0 ? -normal : normal

        return HVACWorldObservation(
            center: centroid,
            normal: orientedNormal,
            widthMeters: width,
            heightMeters: height,
            planeFitErrorMeters: planeFitErrorMeters,
            visionConfidence: visionConfidence,
            grilleScore: grilleScore,
            timestamp: timestamp,
            widthDirection: widthDirection(of: corners, normal: orientedNormal)
        )
    }

    /// The mean of the top and the bottom edge, laid into the fitted plane. The two edges of a
    /// real rectangle are parallel, so their mean halves the raycast noise of the single corners.
    private static func widthDirection(of corners: [SIMD3<Float>], normal: SIMD3<Float>) -> SIMD3<Float>? {
        InPlaneDirection.unit((corners[1] - corners[0]) + (corners[2] - corners[3]), inPlaneWithNormal: normal)
    }

    /// Newell's method: an area-weighted normal computed from all four corners at once, so a
    /// corner that is only approximately in-plane still yields a well-defined (if slightly
    /// tilted) plane, rather than the cross product of just two edges which would ignore it.
    private static func newellNormal(of corners: [SIMD3<Float>]) -> SIMD3<Float>? {
        var sum = SIMD3<Float>.zero
        for index in 0..<corners.count {
            let current = corners[index]
            let next = corners[(index + 1) % corners.count]
            sum.x += (current.y - next.y) * (current.z + next.z)
            sum.y += (current.z - next.z) * (current.x + next.x)
            sum.z += (current.x - next.x) * (current.y + next.y)
        }
        let length = simd_length(sum)
        // A near-zero sum means the four points are (near) collinear: there is no well-defined plane.
        guard length > duplicatePointEpsilonMeters else { return nil }
        return sum / length
    }

    private static func hasDuplicatePoint(_ corners: [SIMD3<Float>]) -> Bool {
        for i in 0..<corners.count {
            for j in (i + 1)..<corners.count where simd_distance(corners[i], corners[j]) < duplicatePointEpsilonMeters {
                return true
            }
        }
        return false
    }

    private static func isFinite(_ vector: SIMD3<Float>) -> Bool {
        vector.x.isFinite && vector.y.isFinite && vector.z.isFinite
    }
}
