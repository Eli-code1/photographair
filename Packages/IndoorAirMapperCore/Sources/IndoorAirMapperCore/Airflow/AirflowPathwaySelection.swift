import simd

/// Which pathways are drawn when a vent has more than can be shown. The longest come first, so a pathway that
/// ends out of sight under furniture is never the only one shown for a vent while another one gets out. Task 50:
/// reaching a return no longer counts, since no pathway is led to one.
enum AirflowPathwaySelection {
    static func length(_ line: AirflowStreamline) -> Float {
        let points = line.points.map(\.simd)
        return zip(points, points.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
    }

    /// Best first. Equal lengths keep their order, so the result is the same for the same input.
    static func ranked(_ lines: [AirflowStreamline]) -> [AirflowStreamline] {
        let lengths = lines.map(length)
        let order = lines.indices.sorted { (a: Int, b: Int) -> Bool in
            lengths[a] == lengths[b] ? a < b : lengths[a] > lengths[b]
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
