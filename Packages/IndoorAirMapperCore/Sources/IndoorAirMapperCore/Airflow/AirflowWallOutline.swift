import simd

/// The room's walls seen from above, as line segments on the floor plane (X and Z). RoomPlan keeps no floor
/// outline, only one floor rectangle, and the box around a room turned in the scan, or shaped like an L, holds
/// space outside its walls. This tells inside from outside by the walls themselves.
struct AirflowWallOutline: Sendable {
    private let segments: [(SIMD2<Float>, SIMD2<Float>)]

    init(walls: [RoomSurface]) {
        segments = walls.compactMap { wall in
            let corners = wall.worldCorners.filter(SpatialMath.isFinite)
            guard corners.count == 4 else { return nil }
            // The two lowest corners are the wall's foot on the floor.
            let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            guard simd_distance(foot[0], foot[1]) > AirflowConstants.degenerateLength else { return nil }
            return (foot[0], foot[1])
        }
    }

    /// Rays cast this many ways from a point. RoomPlan walls meet only roughly, so a ray can slip through a gap
    /// at a corner; a majority of rays decides.
    private static let rayCount = 8
    /// Turned off the room's own axes, so a ray is unlikely to run exactly through the corner where two walls meet.
    private static let rayAngleOffset: Float = 0.137

    /// True when `point` lies inside the walls seen from above: most rays from it cross the walls an odd number
    /// of times. With fewer than three walls there is no outline to test, and every point counts as inside.
    func contains(_ point: SIMD3<Float>) -> Bool {
        guard segments.count >= 3, SpatialMath.isFinite(point) else { return true }
        let origin = SIMD2(point.x, point.z)
        var inside = 0
        for index in 0..<Self.rayCount {
            let angle = Self.rayAngleOffset + 2 * Float.pi * Float(index) / Float(Self.rayCount)
            let direction = SIMD2(cos(angle), sin(angle))
            let crossings = segments.filter { Self.ray(from: origin, along: direction, crosses: $0) }.count
            if !crossings.isMultiple(of: 2) { inside += 1 }
        }
        return inside * 2 > Self.rayCount
    }

    /// Audit PLACE-8: outside the walls, and not only by the count of crossings: at least half of the rays from it
    /// cross no wall at all, so the walls don't surround it. A full partition makes the count of crossings even
    /// inside a room, but every ray from there still meets a wall.
    func isOpenlyOutside(_ point: SIMD3<Float>) -> Bool {
        guard segments.count >= 3, SpatialMath.isFinite(point), !contains(point) else { return false }
        let origin = SIMD2(point.x, point.z)
        var escaping = 0
        for index in 0..<Self.rayCount {
            let angle = Self.rayAngleOffset + 2 * Float.pi * Float(index) / Float(Self.rayCount)
            let direction = SIMD2(cos(angle), sin(angle))
            if !segments.contains(where: { Self.ray(from: origin, along: direction, crosses: $0) }) { escaping += 1 }
        }
        return escaping * 2 >= Self.rayCount
    }

    /// Review 2 of task 143: inside the walls, or walled in on every side. A full partition makes the count of crossings
    /// even inside a room, but every ray from there still meets a wall; outside the room, beyond an outer door, some
    /// rays meet none. With fewer than three walls every point counts.
    func isWalledIn(_ point: SIMD3<Float>) -> Bool {
        guard segments.count >= 3, SpatialMath.isFinite(point) else { return true }
        if contains(point) { return true }
        let origin = SIMD2(point.x, point.z)
        return (0..<Self.rayCount).allSatisfy { index in
            let angle = Self.rayAngleOffset + 2 * Float.pi * Float(index) / Float(Self.rayCount)
            let direction = SIMD2(cos(angle), sin(angle))
            return segments.contains { Self.ray(from: origin, along: direction, crosses: $0) }
        }
    }

    /// Distance seen from above from `point` to the nearest wall; infinity when there are no walls.
    func distance(from point: SIMD3<Float>) -> Float {
        nearestFoot(from: point)?.distance ?? .infinity
    }

    /// The nearest wall's foot seen from above: how far it is, and the level unit direction from it to `point`,
    /// which is the wall's side toward the room when `point` is in the room. The direction is nil when `point`
    /// lies on the foot itself. Nil when there are no walls.
    func nearestFoot(from point: SIMD3<Float>) -> (distance: Float, towardPoint: SIMD2<Float>?)? {
        let flat = SIMD2(point.x, point.z)
        let nearest = segments.map { a, b -> SIMD2<Float> in
            let along = b - a
            let share = min(1, max(0, simd_dot(flat - a, along) / simd_length_squared(along)))
            return a + share * along
        }.min { simd_distance(flat, $0) < simd_distance(flat, $1) }
        guard let nearest else { return nil }
        let distance = simd_distance(flat, nearest)
        return (distance, distance > AirflowConstants.degenerateLength ? (flat - nearest) / distance : nil)
    }

    /// The middle of the floor inside the walls, seen from above: the mean of the points of a fine grid over
    /// `bounds` that lie inside. For an L shaped room it lies where most of the floor is, not in the cut corner.
    /// Nil when no point of the grid is inside.
    func floorMiddle(in bounds: AirflowBox) -> SIMD2<Float>? {
        let xs = Self.floorMiddleSteps(from: bounds.minimum.x, to: bounds.maximum.x)
        let zs = Self.floorMiddleSteps(from: bounds.minimum.z, to: bounds.maximum.z)
        var sum = SIMD2<Float>(repeating: 0)
        var count = 0
        for x in xs {
            for z in zs where contains(SIMD3(x, bounds.minimum.y, z)) {
                sum += SIMD2(x, z)
                count += 1
            }
        }
        return count > 0 ? sum / Float(count) : nil
    }

    /// The middles of the grid cells across one side of the bounds, `floorMiddleGridMeters` apart. Task 143 (store
    /// audit pass 12): at most `maximumFloorMiddleStepsPerAxis`, wider apart across a room saved larger than that (a
    /// corrupt file), and none across a side that is no finite number: the loop used to add the step to a running
    /// sum, which at a few kilometres out never grew and so never ended.
    static func floorMiddleSteps(from lower: Float, to upper: Float) -> [Float] {
        let extent = upper - lower
        guard extent.isFinite, extent > 0 else { return [] }
        let cap = AirflowConstants.maximumFloorMiddleStepsPerAxis
        let step = max(AirflowConstants.floorMiddleGridMeters, extent / Float(cap))
        let count = min(cap, Int((extent / step).rounded(.up)))
        return (0..<count).map { lower + (Float($0) + 0.5) * step }.filter { $0 < upper }
    }

    private static func ray(from origin: SIMD2<Float>, along direction: SIMD2<Float>, crosses segment: (SIMD2<Float>, SIMD2<Float>)) -> Bool {
        let edge = segment.1 - segment.0
        let denominator = direction.x * edge.y - direction.y * edge.x
        guard abs(denominator) > AirflowConstants.degenerateLength else { return false }
        let offset = segment.0 - origin
        let alongRay = (offset.x * edge.y - offset.y * edge.x) / denominator
        let alongSegment = (offset.x * direction.y - offset.y * direction.x) / denominator
        return alongRay > 0 && alongSegment >= 0 && alongSegment < 1
    }
}
