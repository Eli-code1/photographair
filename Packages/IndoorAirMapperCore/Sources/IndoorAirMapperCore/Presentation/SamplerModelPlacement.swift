import simd

/// How the review turns a true-scale sampler illustration. The model stands upright (world up)
/// and only its heading is chosen here; the stored transform itself is never changed.
public enum SamplerModelPlacement {
    /// Below this horizontal length a direction is treated as vertical: it gives no heading.
    static let minimumHorizontalLength: Float = 0.1

    /// Radians about world +Y that turn the model's front (+Z) to face along the horizontal part
    /// of the recorded surface normal, or, when that is missing or vertical (a sampler on a
    /// table), along the stored transform's local +Z. Zero when neither has a heading.
    public static func facingYaw(surfaceNormal: SIMD3<Float>?, transform: simd_float4x4) -> Float {
        let forward = SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        for direction in [surfaceNormal, forward].compactMap({ $0 }) {
            let horizontal = SIMD2<Float>(direction.x, direction.z)
            let length = simd_length(horizontal)
            if length.isFinite, length >= minimumHorizontalLength {
                return atan2(horizontal.x, horizontal.y)
            }
        }
        return 0
    }
}
