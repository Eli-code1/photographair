import Foundation
import simd

/// Readable estimated pathways (spec §66): one per supply throw at the Less detail level, a bundle per supply
/// at Normal and More.
///
/// Each streamline follows the unit field direction in fixed steps, so point spacing says nothing about how fast
/// air moves. It is a path, never a speed.
public enum StreamlineGenerator {
    /// Empty when there is no usable geometry, because without walls a pathway would run through them (spec §64).
    public static func streamlines(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> [AirflowStreamline] {
        pathways(input: input, estimator: estimator).drawn
    }

    /// Everything traced, and what of it is drawn. Notes about a vent are made from `traced`, so leaving a
    /// pathway out for readability never makes a vent look blocked.
    struct Pathways {
        var traced: [AirflowStreamline] = []
        var drawn: [AirflowStreamline] = []
    }

    static func pathways(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> Pathways {
        let input = AirflowVentPlacement.placed(input).input
        let field = estimator.field(for: input)
        guard let space = field.space else { return Pathways() }
        let room = Room(field: field, space: space)
        var result = Pathways()
        var groups: [[AirflowStreamline]] = []
        for vent in input.hvac {
            let around = room.around(vent)
            let traced = AirflowPathwaySeeds.supplySeeds(for: vent).compactMap { seed in
                trace(from: seed, of: vent, room: around).map { (throwIndex: seed.throwIndex, line: $0) }
            }
            guard !traced.isEmpty else { continue }
            result.traced += traced.map(\.line)
            let kept: [AirflowStreamline]
            switch input.settings.detail {
            case .less:
                // One pathway per throw, as ever, but the most telling of the bundle traced for it.
                let throwIndices = Set(traced.map(\.throwIndex)).sorted()
                kept = throwIndices.compactMap { index in
                    AirflowPathwaySelection.ranked(traced.filter { $0.throwIndex == index }.map(\.line)).first
                }
            case .normal, .more:
                kept = traced.map(\.line)
            }
            // Best first, so dropping copies and thinning keep the most telling pathway of the vent.
            groups.append(AirflowPathwaySpread.spread(AirflowPathwaySelection.ranked(kept)))
        }
        result.drawn = AirflowPathwaySelection.thinned(groups, toAtMost: AirflowConstants.maximumPathwaysPerRoom)
        return result
    }

    /// The field and room a pathway is traced through. A vent inside a piece of furniture's box (a floor register
    /// under a sofa) sees that furniture removed until its air has left the box, because RoomPlan's one box per
    /// object is not proof of a solid there. For every other vent the furniture stays an obstacle.
    private struct Room {
        let field: AirflowField
        let space: AirflowSpace
        var ignored: Set<Int> = []

        /// Same test as the estimate's "inside furniture" note, so the note and the drawing always agree.
        func around(_ vent: HVACAnnotation) -> Room {
            var copy = self
            copy.ignored = space.obstacles(containingAnyOf: [vent.transform.position], tolerance: AirflowConstants.ventInsideObjectToleranceMeters)
            return copy
        }

        /// The room as seen while the air is still inside the ignored boxes.
        var start: (field: AirflowField, space: AirflowSpace) {
            guard !ignored.isEmpty else { return (field, space) }
            let open = space.ignoring(ignored)
            return (field.replacingSpace(open), open)
        }
    }

    /// The seed point counts toward the limit, so 15 m in 0.10 m steps gives at most 151 points.
    private static let maximumPointCount = Int((AirflowConstants.streamlineMaximumLengthMeters / AirflowConstants.streamlineStepMeters).rounded()) + 1

    /// The pathway starts along its own seed direction and hands over to the field over `throwBlendLengthMeters`,
    /// so the pathways of one bundle open as a fan instead of lying on top of each other.
    private static func trace(from seedValue: AirflowPathwaySeed, of vent: HVACAnnotation, room: Room) -> AirflowStreamline? {
        let seed = seedValue.facePoint + seedValue.direction * AirflowConstants.streamlineSeedOffsetMeters
        let space = room.start.space
        // A supply aimed into its own wall, or placed outside the scanned room, has no pathway to show. The way out
        // is checked from the vent's center: a detected face is often tilted a few degrees against the simplified
        // room model, so the edge of a floor register can dip below the model's floor while its air still rises.
        guard space.isUsable(seed),
              space.trace(from: vent.transform.position, to: seed, ignoringFirstMeters: AirflowConstants.mountingSurfaceToleranceMeters) == .clear
        else {
            AppLog.airflow.debug("Skipped a streamline whose seed is not in usable room space")
            return nil
        }
        return follow(from: seed, hvacID: seedValue.hvacID, throwDirection: seedValue.direction, room: room)
    }

    private static func follow(from seed: SIMD3<Float>, hvacID: UUID, throwDirection: SIMD3<Float>, room: Room) -> AirflowStreamline {
        var (field, space) = room.start
        var isIgnoringFurniture = !room.ignored.isEmpty
        var points = [seed]
        var current = seed
        var travelled: Float = 0
        var driftStartIndex: Int?
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline {
            AirflowStreamline(sourceHVACID: hvacID, points: points.map(CodableVector3.init), termination: termination, kind: .supplyDischarge, driftStartIndex: driftStartIndex)
        }

        /// Where the air stream is stopped for good (in a corner, or where its influences cancel) while the room
        /// has a return or exhaust, the throw is spent there and general drift carries the air on. Without one
        /// nothing says where the air goes next, and the pathway ends.
        func carriesOnAsDrift() -> Bool {
            guard driftStartIndex == nil, !field.sinks.isEmpty else { return false }
            driftStartIndex = points.count - 1
            return true
        }

        while true {
            // Once out of the furniture box it started in, the pathway meets that furniture like any other.
            if isIgnoringFurniture, !room.space.isInside(current, anyOf: room.ignored) {
                (field, space) = (room.field, room.space)
                isIgnoringFurniture = false
            }
            if field.isNearSink(current) { return finish(.reachedSink) }
            if points.count >= maximumPointCount { return finish(.maximumLength) }
            // Once past the supply's throw the pathway stays general drift, even if it passes another supply's throw.
            if driftStartIndex == nil, field.throwShare(at: current) < AirflowConstants.airStreamEndShare {
                driftStartIndex = points.count - 1
            }
            let fieldDirection = driftStartIndex == nil ? field.direction(at: current) : field.driftDirection(at: current)
            guard var direction = fieldDirection else {
                if carriesOnAsDrift() { continue }
                return finish(.stagnated)
            }
            if driftStartIndex == nil, travelled < AirflowConstants.throwBlendLengthMeters {
                let own = 1 - travelled / AirflowConstants.throwBlendLengthMeters
                direction = AirflowVents.unit(own * throwDirection + (1 - own) * direction) ?? direction
            }
            travelled += AirflowConstants.streamlineStepMeters
            let next = current + direction * AirflowConstants.streamlineStepMeters
            switch space.trace(from: current, to: next) {
            case .clear:
                points.append(next)
                current = next
            case .blocked(let stop, let normal):
                appendIfDistinct(stop, to: &points)
                switch redirect(from: stop, direction: direction, turningHeadOnToward: field.driftDirection(at: stop), along: normal, space: space, points: &points) {
                case .moved(let end):
                    current = end
                case .ended(let termination):
                    if termination == .hitWall, carriesOnAsDrift() {
                        current = points[points.count - 1]
                        continue
                    }
                    return finish(termination)
                }
            case .leftRoom(let exit):
                appendIfDistinct(exit, to: &points)
                return finish(.leftRoom)
            }
        }
    }

    private enum Redirect {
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
    private static func redirect(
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

    private enum SurfaceStep {
        case finished(Redirect)
        case blocked(at: SIMD3<Float>, normal: SIMD3<Float>)
    }

    private static func step(from start: SIMD3<Float>, along unit: SIMD3<Float>, space: AirflowSpace, points: inout [SIMD3<Float>]) -> SurfaceStep {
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
    private static func tangent(of direction: SIMD3<Float>, onSurfaceWith normal: SIMD3<Float>) -> SIMD3<Float>? {
        let alongSurface = direction - simd_dot(direction, normal) * normal
        guard simd_length(alongSurface) >= AirflowConstants.surfaceRedirectMinimumTangent else { return nil }
        return AirflowVents.unit(alongSurface)
    }

    private static func appendIfDistinct(_ point: SIMD3<Float>, to points: inout [SIMD3<Float>]) {
        guard let last = points.last, simd_distance(last, point) > AirflowConstants.degenerateLength else { return }
        points.append(point)
    }
}
