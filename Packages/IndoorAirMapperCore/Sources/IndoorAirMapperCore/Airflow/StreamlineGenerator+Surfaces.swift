import simd

/// How a pathway moves along the surfaces it meets: turning along a wall, the floor, or furniture, following the
/// edge where two meet, and leaving the underside of furniture through an open side.
extension StreamlineGenerator {
    /// Straight out under the cover through the chosen side, at the height of its underside, until the pathway is
    /// `coverExitMarginMeters` past the edge. A leg or a chair in the way is met like any surface.
    static func leave(from start: SIMD3<Float>, by way: AirflowCoverEscape.Way, space: AirflowSpace, points: inout [SIMD3<Float>]) -> Redirect {
        var current = start
        while simd_dot(current - way.edgeCenter, way.outward) < AirflowConstants.coverExitMarginMeters {
            guard points.count < maximumPointCount else { return .ended(.maximumLength) }
            let next = current + way.outward * AirflowConstants.streamlineStepMeters
            switch space.trace(from: current, to: next) {
            case .clear:
                points.append(next)
                current = next
            case .blocked(let stop, let normal):
                appendIfDistinct(stop, to: &points)
                switch redirect(from: stop, direction: way.outward, turningHeadOnToward: nil, along: normal, space: space, points: &points) {
                case .moved(let end): current = end
                case .ended(let termination): return .ended(termination)
                }
            case .leftRoom(let exit):
                appendIfDistinct(exit, to: &points)
                return .ended(.leftRoom)
            }
        }
        return .moved(to: current)
    }

    enum Redirect {
        case moved(to: SIMD3<Float>)
        case ended(StreamlineTermination)
    }

    /// One step along the surface a pathway has met, so that air arriving at the floor is shown moving across it
    /// instead of ending there (spec §64). Where that step meets a second surface it follows the edge between the
    /// two. The pathway ends in a corner it cannot leave, or where it would run back over itself.
    ///
    /// Air that meets a surface head on (a jet straight at a cabinet, or straight down at the floor) spreads out
    /// along it. Its own direction says nothing about which way, so it turns the way the general drift points
    /// along that surface, toward the returns and exhausts. With no return or exhaust in the room nothing says
    /// which way, and the pathway ends there.
    static func redirect(
        from start: SIMD3<Float>,
        direction: SIMD3<Float>,
        turningHeadOnToward drift: SIMD3<Float>?,
        along normal: SIMD3<Float>,
        space: AirflowSpace,
        points: inout [SIMD3<Float>]
    ) -> Redirect {
        guard let alongSurface = tangent(of: direction, onSurfaceWith: normal) ?? drift.flatMap({ tangent(of: $0, onSurfaceWith: normal) })
        else { return .ended(.hitWall) }
        switch step(from: start, along: alongSurface, space: space, points: &points) {
        case .finished(let result):
            return result
        case .blocked(let corner, let secondNormal):
            // In the edge between two surfaces only the direction along the edge is left. Where the pathway's own
            // direction runs almost straight across the edge (air under a table top meeting the wall the table
            // stands against), the general drift says which way along it, as it does for a surface met head on.
            let edge = simd_cross(normal, secondNormal)
            guard let edgeUnit = AirflowVents.unit(edge) else { return .ended(.hitWall) }
            func alongEdge(_ heading: SIMD3<Float>) -> SIMD3<Float>? {
                tangent(of: edgeUnit * simd_dot(heading, edgeUnit), onSurfaceWith: secondNormal)
            }
            guard let along = alongEdge(direction) ?? drift.flatMap(alongEdge),
                  case .finished(let result) = step(from: corner, along: along, space: space, points: &points)
            else { return .ended(.hitWall) }
            return result
        }
    }

    enum SurfaceStep {
        case finished(Redirect)
        case blocked(at: SIMD3<Float>, normal: SIMD3<Float>)
    }

    static func step(from start: SIMD3<Float>, along unit: SIMD3<Float>, space: AirflowSpace, points: inout [SIMD3<Float>]) -> SurfaceStep {
        guard points.count < maximumPointCount else { return .finished(.ended(.maximumLength)) }
        let end = start + unit * AirflowConstants.streamlineStepMeters
        switch space.trace(from: start, to: end) {
        case .clear:
            // The field can point one way on one side of a spot and the other way just past it. Fixed steps
            // would then shuttle across that spot until the length limit, drawing a knot that means nothing.
            let revisits = points.contains { simd_distance($0, end) < AirflowConstants.surfaceRevisitDistanceMeters }
            guard !revisits else { return .finished(.ended(.stagnated)) }
            points.append(end)
            return .finished(.moved(to: end))
        case .leftRoom(let exit):
            appendIfDistinct(exit, to: &points)
            return .finished(.ended(.leftRoom))
        case .blocked(let stop, let normal):
            appendIfDistinct(stop, to: &points)
            return .blocked(at: stop, normal: normal)
        }
    }

    /// The unit direction of `direction` along the surface with `normal`, or nil when the surface is met head on.
    static func tangent(of direction: SIMD3<Float>, onSurfaceWith normal: SIMD3<Float>) -> SIMD3<Float>? {
        let alongSurface = direction - simd_dot(direction, normal) * normal
        guard simd_length(alongSurface) >= AirflowConstants.surfaceRedirectMinimumTangent else { return nil }
        return AirflowVents.unit(alongSurface)
    }

    static func appendIfDistinct(_ point: SIMD3<Float>, to points: inout [SIMD3<Float>]) {
        guard let last = points.last, simd_distance(last, point) > AirflowConstants.degenerateLength else { return }
        points.append(point)
    }
}
