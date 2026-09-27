import simd

/// A few readable estimated pathways, one per supply arrow (spec §66).
///
/// Each streamline follows the unit field direction in fixed steps, so point spacing says nothing about how fast
/// air moves. It is a path, never a speed.
public enum StreamlineGenerator {
    /// Empty when there is no usable geometry, because without walls a pathway would run through them (spec §64).
    public static func streamlines(input: AirflowInput, estimator: QualitativeAirflowEstimator) -> [AirflowStreamline] {
        let field = estimator.field(for: input)
        guard let space = field.space else { return [] }
        let seedArrows = input.hvac.flatMap(AirflowVents.arrows).filter { $0.kind == .supplyDischarge }
        return seedArrows.compactMap { trace(from: $0, field: field, space: space) }
    }

    /// The seed point counts toward the limit, so 15 m in 0.10 m steps gives at most 151 points.
    private static let maximumPointCount = Int((AirflowConstants.streamlineMaximumLengthMeters / AirflowConstants.streamlineStepMeters).rounded()) + 1

    private static func trace(from arrow: AirflowArrow, field: AirflowField, space: AirflowSpace) -> AirflowStreamline? {
        let origin = arrow.origin.simd
        let seed = origin + arrow.direction.simd * AirflowConstants.streamlineSeedOffsetMeters
        // A supply aimed into its own wall, or placed outside the scanned room, has no pathway to show.
        guard space.isUsable(seed),
              space.trace(from: origin, to: seed, ignoringFirstMeters: AirflowConstants.mountingSurfaceToleranceMeters) == .clear
        else {
            AppLog.airflow.debug("Skipped a streamline whose seed is not in usable room space")
            return nil
        }

        var points = [seed]
        var current = seed
        func finish(_ termination: StreamlineTermination) -> AirflowStreamline {
            AirflowStreamline(sourceHVACID: arrow.hvacID, points: points.map(CodableVector3.init), termination: termination)
        }

        while true {
            if field.isNearSink(current) { return finish(.reachedSink) }
            if points.count >= maximumPointCount { return finish(.maximumLength) }
            guard let direction = field.direction(at: current) else { return finish(.stagnated) }
            let next = current + direction * AirflowConstants.streamlineStepMeters
            switch space.trace(from: current, to: next) {
            case .clear:
                points.append(next)
                current = next
            case .blocked(let stop):
                appendIfDistinct(stop, to: &points)
                return finish(.hitWall)
            case .leftRoom(let exit):
                appendIfDistinct(exit, to: &points)
                return finish(.leftRoom)
            }
        }
    }

    private static func appendIfDistinct(_ point: SIMD3<Float>, to points: inout [SIMD3<Float>]) {
        guard let last = points.last, simd_distance(last, point) > AirflowConstants.degenerateLength else { return }
        points.append(point)
    }
}
