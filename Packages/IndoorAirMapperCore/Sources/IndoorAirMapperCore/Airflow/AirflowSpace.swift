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

    /// Where a->b first enters the box, or nil if it never does (slab method): the fraction along the segment and
    /// the outward normal of the face it enters through. A segment that starts inside has fraction 0 and no single
    /// face, so its normal points back along the segment.
    func entry(from a: SIMD3<Float>, to b: SIMD3<Float>) -> (parameter: Float, normal: SIMD3<Float>)? {
        let direction = b - a
        var near: Float = 0
        var far: Float = 1
        var nearAxis: Int?
        for axis in 0..<3 {
            if abs(direction[axis]) < AirflowConstants.degenerateLength {
                if a[axis] < minimum[axis] || a[axis] > maximum[axis] { return nil }
                continue
            }
            let first = (minimum[axis] - a[axis]) / direction[axis]
            let second = (maximum[axis] - a[axis]) / direction[axis]
            // Strictly greater, so an exact tie keeps what was found first. A segment that enters through an
            // edge or a corner meets two or three faces at the same fraction, and the face of the earlier axis
            // is named: x before y before z. A segment that starts exactly on a face has fraction 0 there and
            // counts as one that starts inside.
            if min(first, second) > near {
                near = min(first, second)
                nearAxis = axis
            }
            far = min(far, max(first, second))
            if near > far { return nil }
        }
        guard let nearAxis else { return (near, -direction) }
        return (near, Self.axisNormal(nearAxis, against: direction))
    }

    /// Where a segment starting inside the box leaves it: the fraction along a->b (1 when it stays inside) and
    /// the normal of the face it would leave through, pointing back into the box.
    func exit(from a: SIMD3<Float>, to b: SIMD3<Float>) -> (parameter: Float, normal: SIMD3<Float>) {
        let direction = b - a
        var exit = Float.infinity
        var exitAxis: Int?
        for axis in 0..<3 where abs(direction[axis]) >= AirflowConstants.degenerateLength {
            let wall = direction[axis] > 0 ? maximum[axis] : minimum[axis]
            let parameter = (wall - a[axis]) / direction[axis]
            if parameter < exit {
                exit = parameter
                exitAxis = axis
            }
        }
        guard let exitAxis else { return (1, -direction) }
        return (min(1, max(0, exit)), Self.axisNormal(exitAxis, against: direction))
    }

    /// The unit vector along `axis` that faces against `direction`, which is the side a segment arrives from.
    private static func axisNormal(_ axis: Int, against direction: SIMD3<Float>) -> SIMD3<Float> {
        var normal = SIMD3<Float>(repeating: 0)
        normal[axis] = direction[axis] > 0 ? -1 : 1
        return normal
    }
}

/// What happens to air moving along one straight segment.
enum AirflowSegmentOutcome: Equatable {
    case clear
    /// Stopped by a wall, floor, closed door, window, obstacle, or the top of the room. The point is just in front
    /// of it, and the unit normal points from the surface toward the side the segment came from.
    case blocked(at: SIMD3<Float>, normal: SIMD3<Float>)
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
    private var obstacles: [AirflowObstacle]
    private let barriers: [[SIMD3<Float>]]
    private let passages: [[SIMD3<Float>]]
    private let outline: AirflowWallOutline
    /// The middle of the floor inside the walls, seen from above (x, z). Nil without walls to tell inside.
    let floorMiddle: SIMD2<Float>?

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
            case .door where surface.letsAirThrough, .window where surface.letsAirThrough:
                // Task 30: the current state of each door and window comes from RoomOpenings.currentGeometry.
                passages.append(surface.worldCorners)
            case .wall, .floor, .window, .door:
                // A closed or not known door or window is treated as closed, so the picture never invents a path out of the room.
                barriers.append(surface.worldCorners)
            }
        }
        self.barriers = barriers
        self.passages = passages
        outline = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        floorMiddle = outline.floorMiddle(in: bounds)
    }

    /// The nearest wall's foot seen from above, and the level unit direction from it toward `point`.
    func nearestWallFoot(from point: SIMD3<Float>) -> (distance: Float, towardPoint: SIMD2<Float>?)? {
        outline.nearestFoot(from: point)
    }

    /// Task 68: true when the straight line from `source` to `point` runs through a wall, the floor, a closed
    /// door or window, or out of the room. Only these hide a place from a supply's air; furniture does not
    /// (`isHiddenByClosedBody` makes the estimate there a step less sure instead). Crossings within
    /// `ignoringFirstMeters` of `source` are skipped: for a grille, the surface it sits on. A fan line that ends at
    /// a wall stops just in front of it, so from there nothing is skipped.
    func isBehindAWall(_ point: SIMD3<Float>, from source: SIMD3<Float>, ignoringFirstMeters: Float = AirflowConstants.mountingSurfaceToleranceMeters) -> Bool {
        withoutObstacles.trace(from: source, to: point, ignoringFirstMeters: ignoringFirstMeters) != .clear
    }

    /// Inside the room's walls seen from above, which the bounds box alone cannot say for a turned or L shaped room.
    func isInsideWalls(_ point: SIMD3<Float>) -> Bool {
        outline.contains(point)
    }

    /// Audit PLACE-8: outside the walls with half the view open (`AirflowWallOutline.isOpenlyOutside`).
    func isOpenlyOutsideWalls(_ point: SIMD3<Float>) -> Bool {
        outline.isOpenlyOutside(point)
    }

    /// True when the straight line from `source` to `point` runs through a closed body (a cabinet, a sofa). Since
    /// task 68 this makes the estimate at `point` a step less sure, never unestimated: air goes around furniture.
    /// A body that holds the source itself (within `sourceTolerance`) is not in the way, since the vent's air leaves it.
    func isHiddenByClosedBody(_ point: SIMD3<Float>, from source: SIMD3<Float>, sourceTolerance: Float = AirflowConstants.ventInsideObjectToleranceMeters) -> Bool {
        obstacles.contains { obstacle in
            obstacle.isClosedBody
                && !obstacle.contains(source, tolerance: sourceTolerance)
                && obstacle.entry(from: source, to: point) != nil
        }
    }

    /// Indices of the obstacles with a solid part over `point`, such as a table top over a floor register.
    func obstacles(covering point: SIMD3<Float>) -> Set<Int> {
        Set(obstacles.indices.filter { obstacles[$0].covers(point) })
    }

    /// Indices of the obstacles whose box holds any of `points` (within `tolerance`), for `ignoring(_:)`.
    func obstacles(containingAnyOf points: [SIMD3<Float>], tolerance: Float) -> Set<Int> {
        Set(obstacles.indices.filter { index in points.contains { obstacles[index].contains($0, tolerance: tolerance) } })
    }

    /// The same room with the given obstacles taken out. A vent inside a piece of furniture's box uses this until
    /// its air has left that box, because the box is not proof that the furniture is solid there.
    func ignoring(_ indices: Set<Int>) -> AirflowSpace {
        var copy = self
        copy.obstacles = obstacles.indices.filter { !indices.contains($0) }.map { obstacles[$0] }
        return copy
    }

    /// Only the room's surfaces and bounds, no furniture.
    var withoutObstacles: AirflowSpace {
        ignoring(Set(obstacles.indices))
    }

    /// True while `point` is inside any of the given obstacles.
    func isInside(_ point: SIMD3<Float>, anyOf indices: Set<Int>) -> Bool {
        indices.contains { obstacles.indices.contains($0) && obstacles[$0].contains(point) }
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

        var blocking: [(distance: Float, normal: SIMD3<Float>)] = barriers.compactMap { corners in
            guard let distance = SpatialMath.segmentIntersection(from: a, to: b, rectangleCorners: corners).flatMap(distanceAlong),
                  let normal = Self.normal(of: corners)
            else { return nil }
            return (distance, normal)
        }
        blocking += obstacles.compactMap { obstacle in
            guard let entry = obstacle.entry(from: a, to: b),
                  let distance = distanceAlong(a + entry.parameter * (b - a))
            else { return nil }
            return (distance, entry.normal)
        }
        if !bounds.contains(b, tolerance: AirflowConstants.boundsToleranceMeters) {
            let exit = bounds.exit(from: a, to: b)
            blocking.append((exit.parameter * length, exit.normal))
        }
        let passage = passages.compactMap { corners in
            SpatialMath.segmentIntersection(from: a, to: b, rectangleCorners: corners).flatMap(distanceAlong)
        }.min()

        let nearestBlock = blocking.min { $0.distance < $1.distance }
        if let passage, passage <= (nearestBlock?.distance ?? .infinity) + AirflowConstants.passageCoplanarToleranceMeters {
            return .leftRoom(at: a + unit * passage)
        }
        if let nearestBlock {
            let normal = Self.facing(nearestBlock.normal, against: unit)
            // Backing up along the segment by the standoff over the approach cosine leaves the stop exactly the
            // standoff away from the surface at any angle. Backing up by the standoff alone would leave a grazing
            // segment almost on the surface, where rounding could put the next point behind it.
            let approach = max(abs(simd_dot(unit, normal)), AirflowConstants.minimumApproachCosine)
            let stop = a + unit * max(0, nearestBlock.distance - AirflowConstants.wallStandoffMeters / approach)
            return .blocked(at: stop, normal: normal)
        }
        return .clear
    }

    /// Unit normal of a surface rectangle, or nil when its corners enclose no area.
    private static func normal(of corners: [SIMD3<Float>]) -> SIMD3<Float>? {
        guard corners.count == 4 else { return nil }
        // Same diagonal cross product as the intersection test, so both agree on which plane the surface lies in.
        return AirflowVents.unit(simd_cross(corners[2] - corners[0], corners[3] - corners[1]))
    }

    /// `normal` as a unit vector on the side that `travel` arrives from. Falls back to straight back along the
    /// travel direction when the normal is unusable, which treats the surface as met head on.
    private static func facing(_ normal: SIMD3<Float>, against travel: SIMD3<Float>) -> SIMD3<Float> {
        guard let unit = AirflowVents.unit(normal) else { return -travel }
        return simd_dot(unit, travel) > 0 ? -unit : unit
    }
}
