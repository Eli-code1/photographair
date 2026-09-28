import simd

/// Way points that spread the drift of one supply over the room. Past the air stream, air does not go to an
/// outlet by one line: it spreads through the room. Each drift line goes through its own way point on the free
/// floor, and the way points are spread across the room between where the drift starts and the outlet.
struct AirflowDriftFan {
    private let grid: AirflowDriftGrid
    /// Per cell, how far (seen from above, along the grid) the nearest line drawn so far is.
    private var fromDrawn: [Float]
    /// Routes from drift starts, kept because branches start again and again from the same few points.
    private var fromStarts: [Int: AirflowDriftRoute] = [:]

    init(grid: AirflowDriftGrid) {
        self.grid = grid
        fromDrawn = Array(repeating: .infinity, count: grid.columns * grid.rows)
    }

    /// Marks `points` as drawn: way points keep away from them.
    mutating func markDrawn(_ points: [SIMD3<Float>]) {
        let cells = Set(points.compactMap(grid.cellIndex))
        guard !cells.isEmpty else { return }
        // Distances from the drawn cells spread over the grid in rings; eight neighbors approximate a circle well
        // enough at this cell size to keep way points apart.
        var frontier = Array(cells)
        for cell in frontier { fromDrawn[cell] = 0 }
        var step: Float = 0
        while !frontier.isEmpty, step < AirflowConstants.driftWayPointSpacingMeters * 4 {
            step += AirflowDriftGrid.cell
            var next: [Int] = []
            for cell in frontier {
                let column = cell % grid.columns
                let row = cell / grid.columns
                for dx in -1...1 {
                    for dz in -1...1 where dx != 0 || dz != 0 {
                        let c = column + dx
                        let r = row + dz
                        guard c >= 0, c < grid.columns, r >= 0, r < grid.rows else { continue }
                        let neighbor = r * grid.columns + c
                        guard fromDrawn[neighbor] > step else { continue }
                        fromDrawn[neighbor] = step
                        next.append(neighbor)
                    }
                }
            }
            frontier = next
        }
    }

    /// The next way point for drift from `start` to `outlet`, or nil when the room has no more. It is the spot of
    /// the free floor farthest from what is drawn (ties going to the most open spot), at least
    /// `driftWayPointSpacingMeters` from it, on a reasonable way: going through it costs at most
    /// `driftWayPointDetourFactor` times the direct way, or at most `driftWayPointExtraMeters` more.
    mutating func wayPoint(from start: SIMD3<Float>, to outlet: AirflowDriftRoute) -> SIMD3<Float>? {
        guard let startCell = grid.insideCell(of: start) else { return nil }
        let fromStart: AirflowDriftRoute
        if let known = fromStarts[startCell] {
            fromStart = known
        } else {
            guard let route = AirflowDriftRoute(to: grid.center(startCell), on: grid) else { return nil }
            fromStarts[startCell] = route
            fromStart = route
        }
        let direct = outlet.wayCost(from: startCell)
        guard direct.isFinite else { return nil }
        let allowed = max(direct * AirflowConstants.driftWayPointDetourFactor, direct + AirflowConstants.driftWayPointExtraMeters)
        var best: Int?
        for index in 0..<(grid.columns * grid.rows) where grid.isInside(index) {
            guard grid.clearance[index] >= AirflowConstants.driftWayPointClearanceMeters,
                  fromDrawn[index] >= AirflowConstants.driftWayPointSpacingMeters,
                  fromStart.wayCost(from: index) + outlet.wayCost(from: index) <= allowed
            else { continue }
            if let current = best {
                let better = fromDrawn[index] > fromDrawn[current]
                    || (fromDrawn[index] == fromDrawn[current] && grid.clearance[index] > grid.clearance[current])
                if better { best = index }
            } else {
                best = index
            }
        }
        guard let chosen = best else { return nil }
        let center = grid.center(chosen)
        // Halfway in height between where the drift starts and the outlet, so the line rises or falls gradually.
        return SIMD3(center.x, (start.y + outlet.target.y) / 2, center.z)
    }
}
