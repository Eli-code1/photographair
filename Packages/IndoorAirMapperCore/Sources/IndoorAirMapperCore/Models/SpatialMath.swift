import simd

/// Small geometry helpers shared by metrics, airflow, and HVAC code. All inputs are meters in ARKit world space.
public enum SpatialMath {
    /// Below this, a quad's area vector or a segment's approach to the plane is treated as zero.
    /// RoomPlan and ARKit report positions to roughly millimeter precision, so 1e-6 is far below real data.
    private static let epsilon: Float = 1e-6
    /// How far the corners of a rectangle may be out of one plane. Corners computed from a pose
    /// differ by rounding only, far less than this. More than this is not a rectangle.
    static let coplanarToleranceMeters: Float = 0.001

    public static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        simd_distance(a, b)
    }

    /// Returns the intersection point if segment a->b crosses the rectangle (4 coplanar corners in order).
    /// Either winding works. Points exactly on an edge count as inside. Returns nil for degenerate
    /// or non-finite input rather than guessing a point.
    public static func segmentIntersection(from a: SIMD3<Float>, to b: SIMD3<Float>, rectangleCorners: [SIMD3<Float>]) -> SIMD3<Float>? {
        guard rectangleCorners.count == 4 else { return nil }
        let allPoints = [a, b] + rectangleCorners
        guard allPoints.allSatisfy({ isFinite($0) }) else { return nil }

        let corners = rectangleCorners
        // The cross product of the diagonals points along the winding normal and is robust for any convex quad.
        let areaVector = simd_cross(corners[2] - corners[0], corners[3] - corners[1])
        guard simd_length(areaVector) > epsilon else { return nil }
        let normal = simd_normalize(areaVector)
        // Both diagonals lie in the plane of this normal. The four corners are in one plane when the two
        // diagonals also meet, which is when a corner of one diagonal is as far along the normal as a
        // corner of the other.
        guard abs(simd_dot(normal, corners[1] - corners[0])) <= coplanarToleranceMeters else { return nil }

        let direction = b - a
        let approach = simd_dot(normal, direction)
        guard abs(approach) > epsilon else { return nil }

        let t = simd_dot(normal, corners[0] - a) / approach
        guard t >= 0, t <= 1 else { return nil }
        let point = a + t * direction

        for index in 0..<4 {
            let start = corners[index]
            let end = corners[(index + 1) % 4]
            let side = simd_dot(simd_cross(end - start, point - start), normal)
            if side < -epsilon { return nil }
        }
        return point
    }

    static func isFinite(_ vector: SIMD3<Float>) -> Bool {
        vector.x.isFinite && vector.y.isFinite && vector.z.isFinite
    }
}
