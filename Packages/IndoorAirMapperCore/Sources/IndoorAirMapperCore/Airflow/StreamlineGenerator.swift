import Foundation
import simd

/// Readable estimated pathways (spec §66): one per supply throw at the Less detail level, a bundle per supply
/// at Normal, and at More also pathways traced into each return and exhaust.
///
/// Each streamline follows the unit field direction in fixed steps, so point spacing says nothing about how fast
/// air moves. It is a path, never a speed.
public enum StreamlineGenerator {
    /// Empty when there is no usable geometry, because without walls a pathway would run through them (spec §64).
    public static func streamlines(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> [AirflowStreamline] {
        let field = estimator.field(for: input)
        guard let space = field.space else { return [] }
        var lines: [AirflowStreamline]
        switch input.settings.detail {
        case .less:
            let seedArrows = input.hvac.flatMap(AirflowVents.arrows).filter { $0.kind == .supplyDischarge }
            lines = seedArrows.compactMap { arrow in
                let seed = AirflowPathwaySeed(hvacID: arrow.hvacID, facePoint: arrow.origin.simd, direction: arrow.direction.simd)
                return trace(from: seed, followsSeedDirection: false, field: field, space: space)
            }
        case .normal, .more:
            lines = input.hvac.flatMap(AirflowPathwaySeeds.supplySeeds).compactMap {
                trace(from: $0, followsSeedDirection: true, field: field, space: space)
            }
        }
        if input.settings.detail == .more {
            lines += input.hvac.flatMap { intakeLines(into: $0, field: field, space: space) }
        }
        return AirflowPathwaySeeds.thinnedEvenly(lines, toAtMost: AirflowConstants.maximumPathwaysPerRoom)
    }

    /// The seed point counts toward the limit, so 15 m in 0.10 m steps gives at most 151 points.
    private static let maximumPointCount = Int((AirflowConstants.streamlineMaximumLengthMeters / AirflowConstants.streamlineStepMeters).rounded()) + 1

    /// With `followsSeedDirection` the pathway starts along its own seed direction and hands over to the field
    /// over `throwBlendLengthMeters`, so the pathways of one bundle open as a fan instead of lying on top of each other.
    private static func trace(from seedValue: AirflowPathwaySeed, followsSeedDirection: Bool, field: AirflowField, space: AirflowSpace) -> AirflowStreamline? {
        let origin = seedValue.facePoint
        let seed = origin + seedValue.direction * AirflowConstants.streamlineSeedOffsetMeters
        // A supply aimed into its own wall, or placed outside the scanned room, has no pathway to show.
        guard space.isUsable(seed),
              space.trace(from: origin, to: seed, ignoringFirstMeters: AirflowConstants.mountingSurfaceToleranceMeters) == .clear
        else {
            AppLog.airflow.debug("Skipped a streamline whose seed is not in usable room space")
            return nil
        }
        return follow(from: seed, hvacID: seedValue.hvacID, kind: .supplyDischarge, throwDirection: followsSeedDirection ? seedValue.direction : nil, field: field, space: space)
    }

    /// Pathways from a ring around a return or exhaust, forward through the field. Only those the field actually
    /// delivers to this vent are kept: a pathway that ends anywhere else is dropped, never bent to reach it.
    private static func intakeLines(into vent: HVACAnnotation, field: AirflowField, space: AirflowSpace) -> [AirflowStreamline] {
        let kind: AirflowArrowKind = vent.type == .exhaust ? .exhaustIntake : .returnIntake
        let position = vent.transform.position
        return AirflowPathwaySeeds.intakeSeeds(for: vent).compactMap { seed in
            guard space.isUsable(seed) else { return nil }
            let line = follow(from: seed, hvacID: vent.id, kind: kind, throwDirection: nil, field: field, space: space)
            guard line.termination == .reachedSink,
                  let last = line.points.last,
                  simd_distance(last.simd, position) <= AirflowConstants.sinkClampDistanceMeters
            else { return nil }
            return line
        }
    }

    private static func follow(
        from seed: SIMD3<Float>,
        hvacID: UUID,
        kind: AirflowArrowKind,
        throwDirection: SIMD3<Float>?,
        field: AirflowField,
        space: AirflowSpace
    ) -> AirflowStreamline {
        var points = [seed]
        var current = seed
        var travelled: Float = 0
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline {
            AirflowStreamline(sourceHVACID: hvacID, points: points.map(CodableVector3.init), termination: termination, kind: kind)
        }

        while true {
            if field.isNearSink(current) { return finish(.reachedSink) }
            if points.count >= maximumPointCount { return finish(.maximumLength) }
            guard var direction = field.direction(at: current) else { return finish(.stagnated) }
            if let throwDirection, travelled < AirflowConstants.throwBlendLengthMeters {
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
                switch redirect(from: stop, direction: direction, along: normal, space: space, points: &points) {
                case .moved(let end): current = end
                case .ended(let termination): return finish(termination)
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
    /// two. The pathway ends where it meets a surface head on, in a corner it cannot leave, or where it would run
    /// back over itself.
    private static func redirect(
        from start: SIMD3<Float>,
        direction: SIMD3<Float>,
        along normal: SIMD3<Float>,
        space: AirflowSpace,
        points: inout [SIMD3<Float>]
    ) -> Redirect {
        guard let alongSurface = tangent(of: direction, onSurfaceWith: normal) else { return .ended(.hitWall) }
        switch step(from: start, along: alongSurface, space: space, points: &points) {
        case .finished(let result):
            return result
        case .blocked(let corner, let secondNormal):
            // In the edge between two surfaces only the direction along the edge is left.
            let edge = simd_cross(normal, secondNormal)
            guard let edgeUnit = AirflowVents.unit(edge),
                  let alongEdge = tangent(of: edgeUnit * simd_dot(direction, edgeUnit), onSurfaceWith: secondNormal),
                  case .finished(let result) = step(from: corner, along: alongEdge, space: space, points: &points)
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
