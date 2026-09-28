import simd

/// Way points that spread the drift of one supply over the room. Past the air stream, air does not go to an
/// outlet by one line: it spreads through the room. Each drift line goes through its own way point on the free
/// floor, and the way points are spread across the room between where the drift starts and the outlet.
struct AirflowDriftFan {
    private let grid: AirflowDriftGrid
    /// Per cell, how far (seen from above, along the grid) the nearest line drawn so far is.
    private var fromDrawn: [Float]
    private let lengths: AirflowDriftLengths

    init(grid: AirflowDriftGrid, lengths: AirflowDriftLengths) {
        self.grid = grid
        self.lengths = lengths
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
    /// `driftWayPointSpacingMeters` from it, where the line does not turn back: the way through it is at most
    /// `driftMaximumDetourFactor` times the shortest way around the walls, and at it the line turns by at most
    /// `driftMaximumTurnDegrees`, seen from above. A spot from which the straight way on to the outlet keeps off the
    /// walls comes first.
    /// `near` is where the lengths of the ways from `start` are taken from: a point close to `start` whose lengths
    /// are known already (the branches of one line start within a few tenths of a meter of each other).
    mutating func wayPoint(from start: SIMD3<Float>, near: SIMD3<Float>? = nil, to outlet: AirflowDriftRoute) -> SIMD3<Float>? {
        guard let startCell = grid.insideCell(of: near ?? start), let outletCell = grid.insideCell(of: outlet.target) else { return nil }
        let fromStart = lengths.from(startCell)
        let toOutlet = lengths.from(outletCell)
        let shortest = toOutlet[startCell]
        guard shortest.isFinite else { return nil }
        let allowed = AirflowConstants.driftMaximumDetourFactor * shortest
        let minimumTurnCosine = cos(AirflowConstants.driftMaximumTurnDegrees * .pi / 180)
        let startFlat = SIMD2(start.x, start.z)
        let outletFlat = SIMD2(outlet.target.x, outlet.target.z)
        var candidates: [Int] = []
        for index in 0..<(grid.columns * grid.rows) where grid.isInside(index) {
            guard grid.clearance[index] >= AirflowConstants.driftWayPointClearanceMeters,
                  fromDrawn[index] >= AirflowConstants.driftWayPointSpacingMeters,
                  fromStart[index] + toOutlet[index] <= allowed
            else { continue }
            let here = SIMD2(grid.center(index).x, grid.center(index).z)
            guard let inbound = AirflowDriftFan.unit(here - startFlat), let outbound = AirflowDriftFan.unit(outletFlat - here),
                  simd_dot(inbound, outbound) >= minimumTurnCosine
            else { continue }
            candidates.append(index)
        }
        // Best first: farthest from what is drawn, then the most open spot. The first whose straight way on to the
        // outlet keeps off the walls is taken, and only when there is none the best of the others: a room full of
        // furniture may leave no way that keeps off every wall. The test is made for the best few only.
        candidates.sort { a, b in
            fromDrawn[a] == fromDrawn[b] ? (grid.clearance[a] == grid.clearance[b] ? a < b : grid.clearance[a] > grid.clearance[b]) : fromDrawn[a] > fromDrawn[b]
        }
        let height = (start.y + outlet.target.y) / 2
        let offWalls = candidates.prefix(AirflowConstants.driftWayPointsTestedForWalls).first { index in
            let center = grid.center(index)
            return grid.keepsOffWalls(from: SIMD3(center.x, height, center.z), to: outlet.target)
        }
        guard let chosen = offWalls ?? candidates.first else { return nil }
        let center = grid.center(chosen)
        // Halfway in height between where the drift starts and the outlet, so the line rises or falls gradually.
        return SIMD3(center.x, height, center.z)
    }

    private static func unit(_ vector: SIMD2<Float>) -> SIMD2<Float>? {
        let length = simd_length(vector)
        return length > AirflowConstants.degenerateLength ? vector / length : nil
    }
}

/// Plain lengths of the shortest ways around the walls to a cell, kept for one estimate: branches start again and
/// again from the same few places and every supply heads for the same few outlets.
final class AirflowDriftLengths {
    private let grid: AirflowDriftGrid
    private var known: [Int: [Float]] = [:]

    init(grid: AirflowDriftGrid) {
        self.grid = grid
    }

    func from(_ cell: Int) -> [Float] {
        if let lengths = known[cell] { return lengths }
        let lengths = grid.search(from: cell, weighted: false).remaining
        known[cell] = lengths
        return lengths
    }
}
