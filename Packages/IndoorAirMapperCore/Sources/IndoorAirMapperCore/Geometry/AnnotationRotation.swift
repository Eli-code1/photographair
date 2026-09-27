import Foundation
import simd

/// Rotate (spec §25) without making a stored pose untruthful.
///
/// A vent turns about its own surface normal (local Z), so its plate stays on the surface that
/// was measured. A vent without a measured normal has no measured orientation to turn, so it is
/// not rotatable: turning it would invent one. A sampler turns about the surface normal of its
/// hit when one was recorded, otherwise about world up.
public enum AnnotationRotation {
    public static func canRotateVent(surfaceNormal: SIMD3<Float>?) -> Bool {
        surfaceNormal != nil
    }

    /// `M * rotationZ(radians)`, position kept. Nil when the vent has no measured normal.
    public static func rotatedVent(_ transform: SpatialTransform, surfaceNormal: SIMD3<Float>?, radians: Float) -> SpatialTransform? {
        guard canRotateVent(surfaceNormal: surfaceNormal) else { return nil }
        let rotation = simd_float4x4(simd_quatf(angle: radians, axis: SIMD3<Float>(0, 0, 1)))
        var matrix = transform.simdMatrix * rotation
        matrix.columns.3 = transform.simdMatrix.columns.3
        return try? SpatialTransform(validating: matrix)
    }

    public static func rotatedSampler(_ transform: SpatialTransform, surfaceNormal: SIMD3<Float>?, radians: Float) -> SpatialTransform {
        guard let surfaceNormal, SpatialMath.isFinite(surfaceNormal), simd_length(surfaceNormal) > 1e-6 else {
            return transform.rotatedAboutWorldY(radians: radians)
        }
        // A rotation about a world axis through the sampler's own position.
        let rotation = simd_float4x4(simd_quatf(angle: radians, axis: simd_normalize(surfaceNormal)))
        var matrix = rotation * transform.simdMatrix
        matrix.columns.3 = transform.simdMatrix.columns.3
        return (try? SpatialTransform(validating: matrix)) ?? transform
    }
}
