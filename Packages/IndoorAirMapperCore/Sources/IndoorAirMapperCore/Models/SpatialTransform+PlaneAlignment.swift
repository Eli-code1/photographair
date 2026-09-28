import simd

public extension SpatialTransform {
    /// Builds a pose for a rectangle whose plane normal is `normal` and whose center is `center`,
    /// following the Room geometry convention shared across the app: a rectangle lies in the
    /// local XY plane of its transform, and the surface normal is the local Z axis (see
    /// `RoomSurface`). Used where a center and a plane normal are known but not the turn in the
    /// plane: vents placed by hand, and candidates from files written before the detection
    /// measured the turn. When the turn was measured, use
    /// `planeAligned(center:normal:widthDirection:)`.
    ///
    /// The in-plane rotation (where local X and Y end up pointing) is here a rendering
    /// convention, not an observation. For a wall or other
    /// non-horizontal surface, local Y is world up projected onto the plane, so the rectangle's
    /// height reads as vertical, matching how a person would expect a vent drawn on a wall to
    /// look. For a ceiling or floor (normal within about 18 degrees of straight up or down, so
    /// world up cannot be projected onto the plane without degenerating), local Y is instead
    /// world -Z projected onto the plane: an arbitrary but stable and reproducible choice.
    static func planeAligned(center: SIMD3<Float>, normal: SIMD3<Float>) throws -> SpatialTransform {
        try planeAligned(center: center, normal: normal, widthDirection: nil)
    }

    /// The same pose, turned in its plane so that local X lies along `widthDirection`, the edge
    /// that the width of the rectangle was measured on. This is for a rectangle whose corners
    /// were measured, where the turn in the plane is an observation and no longer a convention.
    ///
    /// Only the line of `widthDirection` counts: an edge has no front and back, and which end the
    /// camera saw first depends on where it stood. Of the two poses along that line, the one
    /// whose local Y is closer to the conventional one is taken, so a wall vent with a level
    /// edge keeps its height upright and the pose does not flip with the side it was seen from.
    ///
    /// A direction that is nil, not finite, or has no part in the plane gives the conventional
    /// pose. The rectangle is still in its real plane then, which matters more than its turn.
    static func planeAligned(center: SIMD3<Float>, normal: SIMD3<Float>, widthDirection: SIMD3<Float>?) throws -> SpatialTransform {
        // The position is elements 12, 13, and 14 of the 16 numbers of a pose.
        for axis in 0..<3 where !center[axis].isFinite {
            throw SpatialTransformError.nonFiniteElement(index: 12 + axis)
        }
        guard SpatialMath.isFinite(normal), simd_length(normal) > 1e-6 else {
            throw SpatialTransformError.unusableNormal
        }
        let localZ = simd_normalize(normal)

        let isHorizontal = abs(localZ.y) >= 0.95
        let upHint: SIMD3<Float> = isHorizontal ? SIMD3<Float>(0, 0, -1) : SIMD3<Float>(0, 1, 0)
        let projectedUp = upHint - localZ * simd_dot(upHint, localZ)
        // The 0.95 threshold keeps this projection well away from degenerating (world up
        // projected onto a near-horizontal plane would otherwise be almost zero length), but a
        // transform must never be built from a near-zero basis vector regardless.
        guard simd_length(projectedUp) > 1e-6 else {
            throw SpatialTransformError.unusableNormal
        }
        let conventionalY = simd_normalize(projectedUp)
        // X = Y x Z for an orthonormal Y, Z gives a right-handed, determinant +1 basis by
        // construction (X . (Y x Z) = X . X = 1).
        let conventionalX = simd_normalize(simd_cross(conventionalY, localZ))

        var localX = conventionalX
        var localY = conventionalY
        if let widthDirection, let measuredX = InPlaneDirection.unit(widthDirection, inPlaneWithNormal: localZ) {
            // Y = Z x X keeps the basis right handed for any X in the plane.
            let measuredY = simd_cross(localZ, measuredX)
            let agreement = simd_dot(measuredY, conventionalY)
            // A width edge that runs straight up a wall has its Y level, where neither sign is
            // closer to up. The sign of X decides then, so the choice is still reproducible.
            let keepsSign = abs(agreement) > 1e-6 ? agreement > 0 : simd_dot(measuredX, conventionalX) >= 0
            localX = keepsSign ? measuredX : -measuredX
            localY = keepsSign ? measuredY : -measuredY
        }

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
