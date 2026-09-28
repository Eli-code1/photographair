import simd

/// Directions that lie in the plane of a surface, as the HVAC detection uses them for the edges
/// of a vent.
enum InPlaneDirection {
    /// Below this length a vector has no direction worth keeping. Far below the millimeter
    /// precision of ARKit and RoomPlan.
    private static let degenerateLength: Float = 1e-6

    /// `vector` laid into the plane with `normal`, as a unit vector. Nil for non-finite input and
    /// for a vector that has no part in the plane (zero, or along the normal).
    static func unit(_ vector: SIMD3<Float>, inPlaneWithNormal normal: SIMD3<Float>) -> SIMD3<Float>? {
        guard SpatialMath.isFinite(vector), SpatialMath.isFinite(normal) else { return nil }
        let normalLength = simd_length(normal)
        guard normalLength > degenerateLength else { return nil }
        let unitNormal = normal / normalLength
        let inPlane = vector - unitNormal * simd_dot(vector, unitNormal)
        let length = simd_length(inPlane)
        // Compared with the length of the input, so a long vector that leans only a hair out of
        // the normal is not mistaken for a direction.
        guard length > degenerateLength, length > simd_length(vector) * degenerateLength else { return nil }
        return inPlane / length
    }

    /// What one observation says about the width edge, brought in line with what is known so far.
    struct Aligned {
        var direction: SIMD3<Float>
        /// True when the observation called the other edge of the vent its width. Its width and
        /// height are then exchanged as well.
        var sidesAreExchanged: Bool
    }

    /// An edge has no front and back, and which edge of the vent the image calls the width
    /// depends on where the camera stood. So one and the same vent is reported with any of four
    /// directions a quarter turn apart. This picks the one of the four that agrees best with
    /// `reference`, the sum of the directions so far.
    static func align(_ direction: SIMD3<Float>, normal: SIMD3<Float>, to reference: SIMD3<Float>) -> Aligned {
        let quarterTurned = simd_cross(simd_normalize(normal), direction)
        let alongWidth = simd_dot(direction, reference)
        let alongHeight = simd_dot(quarterTurned, reference)
        if abs(alongHeight) > abs(alongWidth) {
            return Aligned(direction: alongHeight < 0 ? -quarterTurned : quarterTurned, sidesAreExchanged: true)
        }
        return Aligned(direction: alongWidth < 0 ? -direction : direction, sidesAreExchanged: false)
    }
}
