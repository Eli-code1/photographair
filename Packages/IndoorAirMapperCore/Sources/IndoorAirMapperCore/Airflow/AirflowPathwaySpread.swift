import simd

/// Keeps a bundle visibly spread. Where the field funnels several pathways of one vent into the same path
/// (a small supply close to its return), the copies would lie on top of each other and read as one line, so
/// only the first is kept: fewer pathways are drawn, never copies.
enum AirflowPathwaySpread {
    /// `lines` in order, without any pathway that stays closer than `bundleMinimumSeparationMeters` to an earlier
    /// kept pathway of the same vent and kind for more than `bundleOverlapShareLimit` of its points.
    static func spread(_ lines: [AirflowStreamline]) -> [AirflowStreamline] {
        var kept: [(line: AirflowStreamline, polyline: Polyline)] = []
        for line in lines {
            let points = line.points.map(\.simd)
            let isCopy = kept.contains { other in
                other.line.sourceHVACID == line.sourceHVACID && other.line.kind == line.kind && other.polyline.isCopied(by: points)
            }
            if !isCopy { kept.append((line, Polyline(points))) }
        }
        return kept.map(\.line)
    }

    /// A kept pathway with its points hashed into cells, so a candidate point is compared only with the few
    /// segments near it instead of the whole pathway.
    private struct Polyline {
        /// Points are at most one step apart, so a segment within the separation of a point has an end within
        /// the separation plus half a step. Cells that size make the neighboring cells hold every such end.
        private static let cellSize = AirflowConstants.bundleMinimumSeparationMeters + AirflowConstants.streamlineStepMeters / 2
        private let points: [SIMD3<Float>]
        private let cells: [SIMD3<Int32>: [Int]]

        init(_ points: [SIMD3<Float>]) {
            self.points = points
            var cells: [SIMD3<Int32>: [Int]] = [:]
            for (index, point) in points.enumerated() {
                cells[Self.cell(of: point), default: []].append(index)
            }
            self.cells = cells
        }

        private static func cell(of point: SIMD3<Float>) -> SIMD3<Int32> {
            SIMD3<Int32>((point / cellSize).rounded(.down))
        }

        private func isNear(_ point: SIMD3<Float>) -> Bool {
            let center = Self.cell(of: point)
            let separation = AirflowConstants.bundleMinimumSeparationMeters
            for dx in Int32(-1)...1 {
                for dy in Int32(-1)...1 {
                    for dz in Int32(-1)...1 {
                        for index in cells[center &+ SIMD3(dx, dy, dz)] ?? [] {
                            let neighbors = points[max(0, index - 1)...min(points.count - 1, index + 1)]
                            if AirflowPathwaySpread.distance(from: point, to: Array(neighbors)) < separation { return true }
                        }
                    }
                }
            }
            return false
        }

        /// True when more than `bundleOverlapShareLimit` of `candidate` lies within the separation of this line.
        /// Stops as soon as enough points are far away to rule that out, which is almost at once for a real fan.
        func isCopied(by candidate: [SIMD3<Float>]) -> Bool {
            guard !candidate.isEmpty else { return false }
            let farAllowed = Double(candidate.count) * (1 - AirflowConstants.bundleOverlapShareLimit)
            var far = 0
            for point in candidate where !isNear(point) {
                far += 1
                if Double(far) >= farAllowed { return false }
            }
            return true
        }
    }

    /// Shortest distance from `point` to the polyline through `polyline`, infinity for an empty one.
    static func distance(from point: SIMD3<Float>, to polyline: [SIMD3<Float>]) -> Float {
        guard let first = polyline.first else { return .infinity }
        var shortest = simd_distance(point, first)
        for (a, b) in zip(polyline, polyline.dropFirst()) {
            let segment = b - a
            let lengthSquared = simd_length_squared(segment)
            let fraction = lengthSquared > 0 ? min(1, max(0, simd_dot(point - a, segment) / lengthSquared)) : 0
            shortest = min(shortest, simd_distance(point, a + fraction * segment))
        }
        return shortest
    }
}
