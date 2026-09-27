import simd

public extension SpatialTransform {
    /// Builds a pose for a rectangle whose plane normal is `normal` and whose center is `center`,
    /// following the Room geometry convention shared across the app: a rectangle lies in the
    /// local XY plane of its transform, and the surface normal is the local Z axis (see
    /// `RoomSurface`). Used for camera-detected HVAC features, where Vision plus a LiDAR raycast
    /// gives a center and a plane normal but never a spin around that normal.
    ///
    /// The in-plane rotation (where local X and Y end up pointing) is a rendering convention,
    /// not an observation: nothing in the detection pipeline measures it. For a wall or other
    /// non-horizontal surface, local Y is world up projected onto the plane, so the rectangle's
    /// height reads as vertical, matching how a person would expect a vent drawn on a wall to
    /// look. For a ceiling or floor (normal within about 18 degrees of straight up or down, so
    /// world up cannot be projected onto the plane without degenerating), local Y is instead
    /// world -Z projected onto the plane: an arbitrary but stable and reproducible choice.
    static func planeAligned(center: SIMD3<Float>, normal: SIMD3<Float>) throws -> SpatialTransform {
        guard SpatialMath.isFinite(center) else {
            throw SpatialTransformError.nonFiniteElement(index: 12)
        }
        guard SpatialMath.isFinite(normal), simd_length(normal) > 1e-6 else {
            throw SpatialTransformError.nonFiniteElement(index: 8)
        }
        let localZ = simd_normalize(normal)

        let isHorizontal = abs(localZ.y) >= 0.95
        let upHint: SIMD3<Float> = isHorizontal ? SIMD3<Float>(0, 0, -1) : SIMD3<Float>(0, 1, 0)
        let projectedUp = upHint - localZ * simd_dot(upHint, localZ)
        // The 0.95 threshold keeps this projection well away from degenerating (world up
        // projected onto a near-horizontal plane would otherwise be almost zero length), but a
        // transform must never be built from a near-zero basis vector regardless.
        guard simd_length(projectedUp) > 1e-6 else {
            throw SpatialTransformError.nonFiniteElement(index: 4)
        }
        let localY = simd_normalize(projectedUp)
        // X = Y x Z for an orthonormal Y, Z gives a right-handed, determinant +1 basis by
        // construction (X . (Y x Z) = X . X = 1).
        let localX = simd_normalize(simd_cross(localY, localZ))

        var matrix = simd_float4x4(
            SIMD4<Float>(localX, 0),
            SIMD4<Float>(localY, 0),
            SIMD4<Float>(localZ, 0),
            SIMD4<Float>(0, 0, 0, 1)
        )
        matrix.columns.3 = SIMD4<Float>(center, 1)
        return try SpatialTransform(validating: matrix)
    }
}
