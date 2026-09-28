import simd

/// Which pathways are drawn when a vent has more than can be shown. The most telling come first: one that
/// reaches a return or exhaust, then the longest. So a pathway that ends out of sight under furniture is never
/// the only one shown for a vent while another one gets out.
enum AirflowPathwaySelection {
    struct Rank: Comparable {
        let reachesSink: Bool
        let length: Float

        static func < (lhs: Rank, rhs: Rank) -> Bool {
            if lhs.reachesSink != rhs.reachesSink { return lhs.reachesSink }
            return lhs.length > rhs.length
        }
    }

    static func rank(_ line: AirflowStreamline) -> Rank {
        let points = line.points.map(\.simd)
        let length = zip(points, points.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        return Rank(reachesSink: line.termination == .reachedSink, length: length)
    }

    /// Best first. Equal ranks keep their order, so the result is the same for the same input.
    static func ranked(_ lines: [AirflowStreamline]) -> [AirflowStreamline] {
        let ranks = lines.map(rank)
        let order = lines.indices.sorted { (a: Int, b: Int) -> Bool in
            ranks[a] == ranks[b] ? a < b : ranks[a] < ranks[b]
        }
        return order.map { lines[$0] }
    }

    /// At most `limit` pathways for the room from per-vent groups, each ranked best first. Every vent keeps a
    /// share of the limit in proportion to how many it has, at least one: its best, plus others picked at even
    /// spacing through the rest so its bundle still reads as spread.
    static func thinned(_ groups: [[AirflowStreamline]], toAtMost limit: Int) -> [AirflowStreamline] {
        let total = groups.reduce(0) { $0 + $1.count }
        guard total > limit else { return groups.flatMap { $0 } }
        guard limit > 0 else { return [] }
        var quotas = groups.map { $0.isEmpty ? 0 : max(1, $0.count * limit / total) }
        // Rounding up to one per vent can go over the limit; take back from the largest shares first.
        while quotas.reduce(0, +) > limit, let largest = quotas.indices.max(by: { quotas[$0] < quotas[$1] }), quotas[largest] > 1 {
            quotas[largest] -= 1
        }
        var kept: [AirflowStreamline] = []
        for (group, quota) in zip(groups, quotas) where quota > 0 && kept.count < limit {
            let share = min(quota, limit - kept.count)
            kept.append(group[0])
            kept += AirflowPathwaySeeds.thinnedEvenly(Array(group.dropFirst()), toAtMost: share - 1)
        }
        return kept
    }
}
