import simd

/// Keeps a bundle visibly spread. Where the field funnels several pathways of one vent into the same path
/// (a small supply close to its return), the copies would lie on top of each other and read as one line, so
/// only the first is kept: fewer pathways are drawn, never copies.
enum AirflowPathwaySpread {
    /// `lines` in order, without any pathway that lies along an earlier kept pathway of the same vent and kind.
    /// Two ways count as lying along: more than `bundleOverlapShareLimit` of a whole line within
    /// `bundleMinimumSeparationMeters` of the other (a copy of a bundle line), and, with `driftMustDiffer` (where
    /// the drift fans out), more than `driftOverlapShareLimit` of one drift part along the other's drift part. Both directions
    /// count, so a short line along a long one goes too. The last `driftOverlapIgnoredEndMeters` of a drift part
    /// are left out, since lines into one outlet must meet there.
    static func spread(_ lines: [AirflowStreamline], driftMustDiffer: Bool = false) -> [AirflowStreamline] {
        var kept = Kept(driftMustDiffer: driftMustDiffer)
        for line in lines { _ = kept.add(line) }
        return kept.lines
    }

    /// The lines kept so far with their prepared point sets, so each new line is checked only against them.
    struct Kept {
        let driftMustDiffer: Bool
        private var entries: [(line: AirflowStreamline, whole: Polyline, drift: Polyline)] = []

        init(driftMustDiffer: Bool) {
            self.driftMustDiffer = driftMustDiffer
        }

        var lines: [AirflowStreamline] { entries.map(\.line) }

        /// Keeps `line` unless it lies along a kept one; true when it was kept.
        mutating func add(_ line: AirflowStreamline) -> Bool {
            let points = line.points.map(\.simd)
            let whole = Polyline(points)
            let driftPoints = driftPart(of: line)
            let drift = Polyline(driftPoints)
            let liesAlong = entries.contains { other in
                guard other.line.sourceHVACID == line.sourceHVACID, other.line.kind == line.kind else { return false }
                if other.whole.mayMeet(whole) {
                    if other.whole.isNear(moreThan: AirflowConstants.bundleOverlapShareLimit, of: points) { return true }
                    if whole.isNear(moreThan: AirflowConstants.bundleOverlapShareLimit, of: other.whole.points) { return true }
                }
                guard driftMustDiffer, other.drift.mayMeet(drift) else { return false }
                return other.drift.isNear(moreThan: AirflowConstants.driftOverlapShareLimit, of: driftPoints)
                    || drift.isNear(moreThan: AirflowConstants.driftOverlapShareLimit, of: other.drift.points)
            }
            guard !liesAlong else { return false }
            entries.append((line, whole, drift))
            return true
        }
    }

    /// The drift part of a line without its first and last `driftOverlapIgnoredEndMeters`: lines branch off where
    /// an air stream ended and lines into one outlet meet at it, so those short pieces are shared by nature. Empty
    /// for a line without drift, or with too short a drift.
    static func driftPart(of line: AirflowStreamline) -> [SIMD3<Float>] {
        guard let start = line.driftStartIndex, line.points.indices.contains(start) else { return [] }
        let points = line.points[start...].map(\.simd)
        var first = 0
        var skipped: Float = 0
        while first < points.count - 1, skipped < AirflowConstants.driftOverlapIgnoredEndMeters {
            skipped += simd_distance(points[first], points[first + 1])
            first += 1
        }
        var end = points.count
        var left: Float = 0
        while end > first + 1, left < AirflowConstants.driftOverlapIgnoredEndMeters {
            left += simd_distance(points[end - 1], points[end - 2])
            end -= 1
        }
        return end > first ? Array(points[first..<end]) : []
    }

    /// A kept pathway with its points hashed into cells, so a candidate point is compared only with the few
    /// segments near it instead of the whole pathway.
    fileprivate struct Polyline {
        /// Points are at most one step apart, so a segment within the separation of a point has an end within
        /// `reach` of it. Cells at least that size mean the ends lie in at most two cells along each axis.
        private static let reach = AirflowConstants.bundleMinimumSeparationMeters + AirflowConstants.streamlineStepMeters / 2
        private static let cellSize = reach
        let points: [SIMD3<Float>]
        private let cells: [Int: [Int]]
        /// The box around the points, grown by the separation.
        private let low: SIMD3<Float>
        private let high: SIMD3<Float>

        init(_ points: [SIMD3<Float>]) {
            self.points = points
            let separation = AirflowConstants.bundleMinimumSeparationMeters
            low = points.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) } - separation
            high = points.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) } + separation
            var cells: [Int: [Int]] = [:]
            for (index, point) in points.enumerated() {
                let cell = Self.cell(of: point)
                cells[Self.key(cell.x, cell.y, cell.z), default: []].append(index)
            }
            self.cells = cells
        }

        private static func cell(of point: SIMD3<Float>) -> SIMD3<Int> {
            SIMD3<Int>((point / cellSize).rounded(.down))
        }

        /// One integer per cell: rooms are far smaller than the million cells each axis leaves room for.
        private static func key(_ x: Int, _ y: Int, _ z: Int) -> Int {
            ((x & 0xFFFFF) << 40) | ((y & 0xFFFFF) << 20) | (z & 0xFFFFF)
        }

        private func isNear(_ point: SIMD3<Float>) -> Bool {
            let low = Self.cell(of: point - Self.reach)
            let high = Self.cell(of: point + Self.reach)
            let separation = AirflowConstants.bundleMinimumSeparationMeters
            for x in low.x...high.x {
                for y in low.y...high.y {
                    for z in low.z...high.z {
                        guard let indices = cells[Self.key(x, y, z)] else { continue }
                        for index in indices {
                            // The point itself, and the segments to its neighbors along the line.
                            if simd_distance_squared(point, points[index]) < separation * separation { return true }
                            if index > 0, AirflowPathwaySpread.distance(from: point, segment: points[index - 1], points[index]) < separation { return true }
                            if index + 1 < points.count, AirflowPathwaySpread.distance(from: point, segment: points[index], points[index + 1]) < separation { return true }
                        }
                    }
                }
            }
            return false
        }

        /// True when more than `share` of `candidate`'s points lie closer than the separation to this line. Stops as
        /// soon as the answer is known either way, which for lines that really differ is almost at once.
        /// True when the grown boxes of the two lines overlap; lines whose boxes lie apart cannot lie along each other.
        func mayMeet(_ other: Polyline) -> Bool {
            !points.isEmpty && !other.points.isEmpty && all(low .<= other.high) && all(other.low .<= high)
        }

        func isNear(moreThan share: Double, of candidate: [SIMD3<Float>]) -> Bool {
            guard !candidate.isEmpty, !points.isEmpty else { return false }
            let needed = Double(candidate.count) * share
            let farAllowed = Double(candidate.count) - needed
            var near = 0
            var far = 0
            for point in candidate {
                if isNear(point) {
                    near += 1
                    if Double(near) > needed { return true }
                } else {
                    far += 1
                    if Double(far) >= farAllowed { return false }
                }
            }
            return false
        }
    }

    /// Shortest distance from `point` to the segment from `a` to `b`.
    static func distance(from point: SIMD3<Float>, segment a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let segment = b - a
        let lengthSquared = simd_length_squared(segment)
        let fraction = lengthSquared > 0 ? min(1, max(0, simd_dot(point - a, segment) / lengthSquared)) : 0
        return simd_distance(point, a + fraction * segment)
    }

    /// Shortest distance from `point` to the polyline through `polyline`, infinity for an empty one.
    static func distance(from point: SIMD3<Float>, to polyline: [SIMD3<Float>]) -> Float {
        guard let first = polyline.first else { return .infinity }
        var shortest = simd_distance(point, first)
        for (a, b) in zip(polyline, polyline.dropFirst()) {
            shortest = min(shortest, distance(from: point, segment: a, b))
        }
        return shortest
    }
}
