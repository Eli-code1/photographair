import Foundation
import simd

/// Past the air stream the drift of a supply fans out through the room (task 34b). Each line's drift takes its own
/// way through a way point on the free floor, and more drift lines branch off where the air streams ended until
/// the supply has its number of lines. They end at the outlets by their shares. The solid air stream stays as it
/// is; the fan is drift.
extension StreamlineGenerator {
    struct Fan {
        let vent: HVACAnnotation
        let detail: AirflowDetail
        let outlets: [AirflowOutlet]
        let routes: [UUID: AirflowDriftRoute]
        let grid: AirflowDriftGrid
        let lengths: AirflowDriftLengths
        let room: Room

        /// At Less a vent keeps one line per throw, and only their drift is led over the free floor.
        var wanted: Int? {
            switch detail {
            case .less: return nil
            case .normal: return AirflowConstants.driftLinesPerSupplyNormal
            case .more: return AirflowConstants.driftLinesPerSupplyMore
            }
        }
    }

    /// The vent's lines with their drift fanned out over the room, `lines` ranked best first. Traced branches are
    /// added to `traced`, so notes and work counts see them.
    static func fannedOut(_ lines: [AirflowStreamline], _ fan: Fan, traced: inout [AirflowStreamline]) -> [AirflowStreamline] {
        var wayPoints = AirflowDriftFan(grid: fan.grid, lengths: fan.lengths)
        var kept = AirflowPathwaySpread.Kept(driftMustDiffer: fan.wanted != nil)
        // First each line's own drift, each through its own way point, toward the outlet it reached. Only the best
        // lines, up to the number the vent should have, are led through way points; the extra lines of a large
        // bundle keep their direct drift, which is traced already.
        let rerouted = fan.wanted ?? lines.count
        for (index, line) in lines.enumerated() {
            let redrawn = index < rerouted ? reroutedDrift(of: line, fan: fan, wayPoints: &wayPoints) ?? line : line
            if redrawn != line { traced.append(redrawn) }
            _ = kept.add(redrawn)
            wayPoints.markDrawn(redrawn.points.map(\.simd))
        }
        guard let wanted = fan.wanted else { return kept.lines }
        // Then branches, until the vent has enough lines. Air leaves the end of a stream across a width, not from one
        // point (under a desk it leaves along the whole open side), so branches start side by side there.
        let starts = kept.lines.flatMap { branchStarts(of: $0, fan: fan) }
        guard !starts.isEmpty else { return kept.lines }
        // Outlets in the order their shares ask for; an outlet that has no way point left is passed over from then
        // on, and only branches actually traced count as tries.
        var plan = outletPlan(for: kept.lines, wanted: wanted, fan: fan)
        var exhausted: Set<UUID> = []
        var attempt = 0
        while kept.lines.count < wanted, attempt < wanted * 2 {
            if !plan.contains(where: { !exhausted.contains($0.id) }) { plan = fan.outlets }
            guard let used = plan.firstIndex(where: { !exhausted.contains($0.id) }) else { break }
            let outlet = plan.remove(at: used)
            guard let route = fan.routes[outlet.id] else { exhausted.insert(outlet.id); continue }
            let (start, base) = starts[attempt % starts.count]
            guard let wayPoint = wayPoints.wayPoint(from: start, near: base, to: route), let toWayPoint = AirflowDriftRoute.leg(from: start, to: wayPoint, on: fan.grid)
            else {
                exhausted.insert(outlet.id)
                continue
            }
            attempt += 1
            let branch = follow(from: start, hvacID: fan.vent.id, throwDirection: nil, choice: attempt, legs: [toWayPoint, route], room: fan.room)
            traced.append(branch)
            _ = kept.add(branch)
            // A branch that was dropped as a copy still marks its way as taken, so the next try goes elsewhere.
            wayPoints.markDrawn(branch.points.map(\.simd) + [wayPoint])
        }
        return kept.lines
    }

    /// Where branches of `line` may start: where its air stream ended, points beside it across the way the air was
    /// going that are free room seen straight from there, and points farther along its drift.
    /// Each start comes with the point its lengths are taken from: the end of the air stream for the starts beside
    /// it, the point itself for the starts farther along.
    private static func branchStarts(of line: AirflowStreamline, fan: Fan) -> [(point: SIMD3<Float>, base: SIMD3<Float>)] {
        guard let index = line.driftStartIndex, line.points.indices.contains(index) else { return [] }
        let end = line.points[index].simd
        let ahead = line.points.indices.contains(index + 1) ? line.points[index + 1].simd : end
        let behind = index > 0 ? line.points[index - 1].simd : end
        let heading = AirflowVents.unit(SIMD3(ahead.x - behind.x, 0, ahead.z - behind.z)) ?? SIMD3(1, 0, 0)
        let across = SIMD3<Float>(-heading.z, 0, heading.x)
        let space = fan.room.space
        let beside = AirflowConstants.driftBranchSideOffsetsMeters.map { end + across * $0 }.filter { point in
            space.isUsable(point) && space.isInsideWalls(point) && space.trace(from: end, to: point) == .clear
        }
        // Farther along its drift a line can split again, the way a fan of air widens as it goes.
        var along: [SIMD3<Float>] = []
        var travelled: Float = 0
        var marks = AirflowConstants.driftBranchAlongMeters.sorted()
        for (a, b) in zip(line.points[index...], line.points[(index + 1)...]) {
            travelled += simd_distance(a.simd, b.simd)
            if let mark = marks.first, travelled >= mark {
                along.append(b.simd)
                marks.removeFirst()
            }
        }
        return ([end] + beside).map { ($0, end) } + along.map { ($0, $0) }
    }

    /// The line with its drift traced again from where its air stream ended, through a way point away from what is
    /// drawn, to the outlet it reached. Nil when it has no drift, reached no outlet, or no way point is left.
    private static func reroutedDrift(of line: AirflowStreamline, fan: Fan, wayPoints: inout AirflowDriftFan) -> AirflowStreamline? {
        guard let start = line.driftStartIndex, line.points.indices.contains(start),
              let outlet = AirflowOutletShare.outlet(reachedBy: line, among: fan.outlets), let route = fan.routes[outlet]
        else { return nil }
        let from = line.points[start].simd
        guard let wayPoint = wayPoints.wayPoint(from: from, to: route), let toWayPoint = AirflowDriftRoute.leg(from: from, to: wayPoint, on: fan.grid)
        else { return nil }
        let drift = follow(from: from, hvacID: line.sourceHVACID, throwDirection: nil, choice: 0, legs: [toWayPoint, route], room: fan.room)
        // A way through the way point that no longer reaches an outlet within the length limit is worse than the
        // direct one.
        let points = Array(line.points[...start]) + drift.points.dropFirst()
        guard drift.termination == .reachedSink, points.count <= maximumPointCount else { return nil }
        var redrawn = line
        redrawn.points = points
        redrawn.termination = drift.termination
        return redrawn
    }

    /// The outlets the branches go to, in order: each outlet's share of all the vent's lines less what it already
    /// has. When those are used up, the outlets follow in turn.
    private static func outletPlan(for lines: [AirflowStreamline], wanted: Int, fan: Fan) -> [AirflowOutlet] {
        var owed: [UUID: Int] = [:]
        for target in AirflowOutletShare.targets(count: wanted, outlets: fan.outlets, detail: fan.detail).compactMap({ $0 }) {
            owed[target.id, default: 0] += 1
        }
        for line in lines {
            if let reached = AirflowOutletShare.outlet(reachedBy: line, among: fan.outlets) { owed[reached, default: 0] -= 1 }
        }
        var plan: [AirflowOutlet] = []
        for outlet in fan.outlets {
            plan += Array(repeating: outlet, count: max(0, owed[outlet.id] ?? 0))
        }
        return plan
    }
}
