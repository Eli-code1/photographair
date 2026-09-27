import simd

/// An axis aligned box used for the room bounds and, in an object's local frame, for obstacles.
struct AirflowBox: Sendable {
    let minimum: SIMD3<Float>
    let maximum: SIMD3<Float>

    func contains(_ point: SIMD3<Float>, tolerance: Float = 0) -> Bool {
        SpatialMath.isFinite(point)
            && all(point .>= minimum - tolerance)
            && all(point .<= maximum + tolerance)
    }

    /// Fraction along a->b where the segment first enters the box, or nil if it never does (slab method).
    func entryParameter(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float? {
        let direction = b - a
        var near: Float = 0
        var far: Float = 1
        for axis in 0..<3 {
            if abs(direction[axis]) < AirflowConstants.degenerateLength {
                if a[axis] < minimum[axis] || a[axis] > maximum[axis] { return nil }
                continue
            }
            let first = (minimum[axis] - a[axis]) / direction[axis]
            let second = (maximum[axis] - a[axis]) / direction[axis]
            near = max(near, min(first, second))
            far = min(far, max(first, second))
            if near > far { return nil }
        }
        return near
    }

    /// Fraction along a->b where a segment starting inside the box leaves it. 1 when it stays inside.
    func exitParameter(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float {
        let direction = b - a
        var exit: Float = 1
        for axis in 0..<3 where abs(direction[axis]) >= AirflowConstants.degenerateLength {
            let wall = direction[axis] > 0 ? maximum[axis] : minimum[axis]
            exit = min(exit, (wall - a[axis]) / direction[axis])
        }
        return max(0, exit)
    }
}

/// A large piece of furniture that air goes around rather than through (spec §65).
struct AirflowObstacle: Sendable {
    private let worldToLocal: simd_float4x4
    private let localBox: AirflowBox

    init?(_ object: RoomObject) {
        let size = simd_abs(object.dimensions.simd)
        guard SpatialMath.isFinite(size), size.max() >= AirflowConstants.obstacleMinimumSizeMeters else { return nil }
        let matrix = object.transform.simdMatrix
        // A singular transform has no inside to test. RoomPlan poses are rigid, so this only rejects corrupt data.
        guard abs(matrix.determinant) > AirflowConstants.degenerateLength else { return nil }
        worldToLocal = matrix.inverse
        localBox = AirflowBox(minimum: -size / 2, maximum: size / 2)
    }

    func contains(_ point: SIMD3<Float>) -> Bool {
        localBox.contains(local(point))
    }

    func entryParameter(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float? {
        localBox.entryParameter(from: local(a), to: local(b))
    }

    private func local(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let result = worldToLocal * SIMD4<Float>(point, 1)
        return SIMD3<Float>(result.x, result.y, result.z)
    }
}

/// What happens to air moving along one straight segment.
enum AirflowSegmentOutcome: Equatable {
    case clear
    /// Stopped by a wall, floor, closed door, window, obstacle, or the top of the room. The point is just in front of it.
    case blocked(at: SIMD3<Float>)
    /// Went out through an opening or an open door.
    case leftRoom(at: SIMD3<Float>)
}

/// The usable air space of a scanned room: its bounds, its large obstacles, and the surfaces air cannot pass.
///
/// Bounds are the box around every surface corner. RoomPlan does not report a ceiling surface, so the top of the
/// box (the tallest wall) acts as the ceiling. The box is an approximation for L shaped rooms, where walls still
/// stop streamlines even though the box includes space outside the room.
struct AirflowSpace: Sendable {
    let bounds: AirflowBox
    private let obstacles: [AirflowObstacle]
    private let barriers: [[SIMD3<Float>]]
    private let passages: [[SIMD3<Float>]]

    /// Nil when there are no surfaces or they enclose no volume (for example a floor alone).
    init?(geometry: RoomGeometry) {
        let corners = geometry.surfaces.flatMap(\.worldCorners).filter(SpatialMath.isFinite)
        guard var minimum = corners.first else { return nil }
        var maximum = minimum
        for corner in corners {
            minimum = simd_min(minimum, corner)
            maximum = simd_max(maximum, corner)
        }
        guard (maximum - minimum).min() > AirflowConstants.degenerateLength else { return nil }
        bounds = AirflowBox(minimum: minimum, maximum: maximum)
        obstacles = geometry.objects.compactMap(AirflowObstacle.init)

        var barriers: [[SIMD3<Float>]] = []
        var passages: [[SIMD3<Float>]] = []
        for surface in geometry.surfaces {
            switch surface.kind {
            case .opening:
                passages.append(surface.worldCorners)
            case .door where surface.doorIsOpen == true:
                passages.append(surface.worldCorners)
            case .wall, .floor, .window, .door:
                // Window open state is not known per surface, and a closed or unknown door is treated as closed,
                // so the picture never invents a path out of the room.
                barriers.append(surface.worldCorners)
            }
        }
        self.barriers = barriers
        self.passages = passages
    }

    func isUsable(_ point: SIMD3<Float>) -> Bool {
        bounds.contains(point, tolerance: AirflowConstants.boundsToleranceMeters)
            && !obstacles.contains { $0.contains(point) }
    }

    /// Follows a->b and reports the first thing it runs into. Crossings within `ignoringFirstMeters` of `a` are skipped,
    /// which lets a segment start on the surface a vent is mounted on.
    func trace(from a: SIMD3<Float>, to b: SIMD3<Float>, ignoringFirstMeters: Float = 0) -> AirflowSegmentOutcome {
        let length = simd_distance(a, b)
        guard length > AirflowConstants.degenerateLength else { return .clear }
        let unit = (b - a) / length

        func distanceAlong(_ hit: SIMD3<Float>) -> Float? {
            let distance = simd_distance(a, hit)
            return distance >= ignoringFirstMeters ? distance : nil
        }

        var blocking: [Float] = barriers.compactMap { corners in
            SpatialMath.segmentIntersection(from: a, to: b, rectangleCorners: corners).flatMap(distanceAlong)
        }
        blocking += obstacles.compactMap { obstacle in
            obstacle.entryParameter(from: a, to: b).flatMap { distanceAlong(a + $0 * (b - a)) }
        }
        if !bounds.contains(b, tolerance: AirflowConstants.boundsToleranceMeters) {
            blocking.append(bounds.exitParameter(from: a, to: b) * length)
        }
        let passage = passages.compactMap { corners in
            SpatialMath.segmentIntersection(from: a, to: b, rectangleCorners: corners).flatMap(distanceAlong)
        }.min()

        let nearestBlock = blocking.min()
        if let passage, passage <= (nearestBlock ?? .infinity) + AirflowConstants.passageCoplanarToleranceMeters {
            return .leftRoom(at: a + unit * passage)
        }
        if let nearestBlock {
            return .blocked(at: a + unit * max(0, nearestBlock - AirflowConstants.wallStandoffMeters))
        }
        return .clear
    }
}
