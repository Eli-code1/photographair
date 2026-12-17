import simd

/// Short arrows on the More layer follow visible supply paths at the arrow's height.
/// The display radius is a drawing convention. It says nothing about the jet's actual width.
enum AirflowDirectionGrid {
    private struct Segment {
        let start: SIMD3<Float>
        let unit: SIMD3<Float>
        let length: Float

        init?(_ a: SIMD3<Float>, _ b: SIMD3<Float>, height: Float) {
            let reach = AirflowConstants.directionGridFanReachMeters
            guard min(a.y, b.y) <= height + reach, max(a.y, b.y) >= height - reach else { return nil }
            let edge = b - a
            let size = simd_length(edge)
            guard size.isFinite, size > AirflowConstants.degenerateLength else { return nil }
            start = a
            unit = edge / size
            length = size
        }

        func closest(to point: SIMD3<Float>) -> SIMD3<Float> {
            start + unit * min(length, max(0, simd_dot(point - start, unit)))
        }
    }

    /// Filter by height once. A distant ceiling jet cannot support an arrow just below it in plan view.
    struct Paths {
        private let paths: [[Segment]]

        init(_ lines: [AirflowStreamline], height: Float) {
            paths = lines.compactMap { line in
                guard line.kind == .supplyDischarge, line.driftStartIndex == nil else { return nil }
                let pieces = zip(line.points, line.points.dropFirst()).compactMap {
                    Segment($0.0.simd, $0.1.simd, height: height)
                }
                return pieces.isEmpty ? nil : pieces
            }
        }

        /// Use each path's nearest visible tangent once, independent of its sampling density.
        /// Omit the arrow where two plausible directions meet at a right angle or oppose each other.
        func direction(at origin: SIMD3<Float>, in space: AirflowSpace) -> SIMD3<Float>? {
            guard !paths.isEmpty, space.isUsable(origin), space.isInsideWalls(origin) else { return nil }
            let reach = AirflowConstants.directionGridFanReachMeters
            var directions: [SIMD3<Float>] = []
            for path in paths {
                var best: (distance: Float, direction: SIMD3<Float>)?
                for segment in path {
                    let point = segment.closest(to: origin)
                    let distance = simd_distance_squared(origin, point)
                    guard distance <= reach * reach, distance < (best?.distance ?? .infinity),
                          space.isUsable(point), space.trace(from: origin, to: point) == .clear else { continue }
                    best = (distance, segment.unit)
                }
                guard let best else { continue }
                guard directions.allSatisfy({ simd_dot($0, best.direction) > 0 }) else { return nil }
                directions.append(best.direction)
            }
            guard !directions.isEmpty else { return nil }
            return simd_normalize(directions.reduce(.zero, +))
        }
    }

    static func arrows(space: AirflowSpace?, streamlines: [AirflowStreamline]) -> [AirflowGridArrow]? {
        guard let space else { return nil }
        let minimum = space.bounds.minimum
        let maximum = space.bounds.maximum
        let height = (minimum.y + maximum.y) / 2
        let paths = Paths(streamlines, height: height)
        var arrows: [AirflowGridArrow] = []
        for x in positions(from: minimum.x, to: maximum.x) {
            for z in positions(from: minimum.z, to: maximum.z) {
                let origin = SIMD3<Float>(x, height, z)
                guard let direction = paths.direction(at: origin, in: space) else { continue }
                let tip = origin + direction * AirflowConstants.directionArrowLengthMeters
                guard space.isUsable(tip), space.isInsideWalls(tip),
                      space.trace(from: origin, to: tip) == .clear else { continue }
                arrows.append(AirflowGridArrow(origin: CodableVector3(origin), direction: CodableVector3(direction)))
            }
        }
        return arrows
    }

    /// Evenly spaced positions across one axis of the room, centered so the margins at both walls are equal. Task 143
    /// (store audit pass 12): at most `maximumDirectionGridPerAxis`, spread wider in a room saved larger than that (a
    /// corrupt file), so its layer can't hang or fill the memory.
    static func positions(from lower: Float, to upper: Float) -> [Float] {
        let extent = upper - lower
        guard extent.isFinite, extent > 0 else { return [] }
        let cap = AirflowConstants.maximumDirectionGridPerAxis
        let spacing = max(AirflowConstants.directionGridSpacingMeters, extent / Float(cap))
        let count = min(cap, max(1, Int((extent / spacing).rounded(.down))))
        let margin = (extent - Float(count - 1) * spacing) / 2
        return (0..<count).map { lower + margin + Float($0) * spacing }
    }
}
