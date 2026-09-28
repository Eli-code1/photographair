import simd

/// The way general drift takes through the room to one return or exhaust. Air does not go through walls, and
/// neither does it stop at the first wall between it and the outlet: it goes around, through the room. Seen from
/// above, the room is a coarse grid of cells inside its walls; each cell knows the next cell on the shortest way
/// to the outlet around the walls. Where nothing stands between a point and the outlet, drift heads straight for it.
struct AirflowDriftRoute: Sendable {
    let target: SIMD3<Float>
    private let walls: AirflowSpace
    private let origin: SIMD2<Float>
    private let columns: Int
    private let rows: Int
    /// The next cell on the way to the outlet, per cell; nil where the outlet cannot be reached.
    private let next: [Int?]
    /// Way left to the outlet along the grid, in meters, per cell.
    private let remaining: [Float]

    private static let cell = AirflowConstants.driftRouteCellMeters

    /// Nil when the room has no walls to lay a grid in, or the grid would be unreasonably large.
    init?(to target: SIMD3<Float>, in space: AirflowSpace) {
        let walls = space.withoutObstacles
        let minimum = SIMD2(walls.bounds.minimum.x, walls.bounds.minimum.z)
        let extent = SIMD2(walls.bounds.maximum.x, walls.bounds.maximum.z) - minimum
        let columns = Int((extent.x / Self.cell).rounded(.up))
        let rows = Int((extent.y / Self.cell).rounded(.up))
        guard columns > 0, rows > 0, columns * rows <= AirflowConstants.maximumDriftRouteCells else { return nil }
        self.target = target
        self.walls = walls
        self.origin = minimum
        self.columns = columns
        self.rows = rows

        let height = (walls.bounds.minimum.y + walls.bounds.maximum.y) / 2
        func center(_ index: Int) -> SIMD3<Float> {
            let point = minimum + (SIMD2(Float(index % columns), Float(index / columns)) + 0.5) * Self.cell
            return SIMD3(point.x, height, point.y)
        }
        let inside = (0..<(columns * rows)).map { walls.isInsideWalls(center($0)) }
        // The outlet's own cell, or the nearest cell inside the walls when the outlet sits right on a wall.
        let targetFlat = SIMD2(target.x, target.z)
        guard let start = inside.indices.filter({ inside[$0] }).min(by: {
            simd_distance(SIMD2(center($0).x, center($0).z), targetFlat) < simd_distance(SIMD2(center($1).x, center($1).z), targetFlat)
        }) else { return nil }

        // Which neighboring cells air can pass between: each straight link is tested against the walls once. A
        // diagonal is open only where both straight links around it are, so no way cuts through a wall's end.
        var eastOpen = Array(repeating: false, count: columns * rows)
        var southOpen = Array(repeating: false, count: columns * rows)
        for index in 0..<(columns * rows) where inside[index] {
            let column = index % columns
            let row = index / columns
            if column + 1 < columns, inside[index + 1] {
                eastOpen[index] = walls.trace(from: center(index), to: center(index + 1)) == .clear
            }
            if row + 1 < rows, inside[index + columns] {
                southOpen[index] = walls.trace(from: center(index), to: center(index + columns)) == .clear
            }
        }
        /// A straight link to the neighbor `dx` columns or `dz` rows away (one of them zero).
        func isStraightOpen(from index: Int, _ dx: Int, _ dz: Int) -> Bool {
            switch (dx, dz) {
            case (1, 0): return eastOpen[index]
            case (-1, 0): return index % columns > 0 && eastOpen[index - 1]
            case (0, 1): return southOpen[index]
            case (0, -1): return index / columns > 0 && southOpen[index - columns]
            default: return false
            }
        }
        func isOpen(from index: Int, _ dx: Int, _ dz: Int) -> Bool {
            guard dx != 0, dz != 0 else { return isStraightOpen(from: index, dx, dz) }
            let across = index + dx
            let down = index + dz * columns
            return isStraightOpen(from: index, dx, 0) && isStraightOpen(from: across, 0, dz)
                && isStraightOpen(from: index, 0, dz) && isStraightOpen(from: down, dx, 0)
        }

        // Shortest ways around the walls from the outlet's cell to every cell (Dijkstra over the 8 neighbors).
        var remaining = Array(repeating: Float.infinity, count: columns * rows)
        var next = [Int?](repeating: nil, count: columns * rows)
        var done = Array(repeating: false, count: columns * rows)
        remaining[start] = 0
        var frontier = AirflowMinimumHeap()
        frontier.push(start, 0)
        while let (index, distance) = frontier.pop() {
            guard !done[index] else { continue }
            done[index] = true
            let column = index % columns
            let row = index / columns
            for dx in -1...1 {
                for dz in -1...1 where dx != 0 || dz != 0 {
                    let c = column + dx
                    let r = row + dz
                    guard c >= 0, c < columns, r >= 0, r < rows else { continue }
                    let neighbor = r * columns + c
                    guard inside[neighbor], !done[neighbor], isOpen(from: index, dx, dz) else { continue }
                    let step = Self.cell * ((dx != 0 && dz != 0) ? Float(2).squareRoot() : 1)
                    guard distance + step < remaining[neighbor] else { continue }
                    remaining[neighbor] = distance + step
                    next[neighbor] = index
                    frontier.push(neighbor, distance + step)
                }
            }
        }
        self.next = next
        self.remaining = remaining
    }

    /// The direction of drift at `point`: straight for the outlet when no wall stands between, otherwise along
    /// the way around the walls, a few cells ahead so the pathway runs smoothly, rising or falling gradually to
    /// the outlet's height. Nil where the grid has no way from here.
    func direction(from point: SIMD3<Float>) -> SIMD3<Float>? {
        if walls.trace(from: point, to: target) == .clear { return AirflowVents.unit(target - point) }
        guard let here = cellIndex(of: point), remaining[here].isFinite else { return AirflowVents.unit(target - point) }
        var ahead = here
        for _ in 0..<AirflowConstants.driftRouteLookaheadCells {
            guard let step = next[ahead] else { break }
            ahead = step
        }
        let aheadCenter = origin + (SIMD2(Float(ahead % columns), Float(ahead / columns)) + 0.5) * Self.cell
        let across = SIMD2(aheadCenter.x - point.x, aheadCenter.y - point.z)
        let acrossLength = simd_length(across)
        guard acrossLength > AirflowConstants.degenerateLength else { return AirflowVents.unit(target - point) }
        let wayLeft = max(remaining[ahead] + acrossLength, AirflowConstants.sinkClampDistanceMeters)
        let rise = (target.y - point.y) * acrossLength / wayLeft
        return AirflowVents.unit(SIMD3(across.x, rise, across.y))
    }

    private func cellIndex(of point: SIMD3<Float>) -> Int? {
        let column = Int(((point.x - origin.x) / Self.cell).rounded(.down))
        let row = Int(((point.z - origin.y) / Self.cell).rounded(.down))
        guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
        return row * columns + column
    }
}

/// A small binary heap of cell indices by distance, for the route search.
private struct AirflowMinimumHeap {
    private var items: [(index: Int, distance: Float)] = []

    mutating func push(_ index: Int, _ distance: Float) {
        items.append((index, distance))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].distance < items[parent].distance else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> (Int, Float)? {
        guard let first = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1
                let right = left + 1
                var smallest = parent
                if left < items.count, items[left].distance < items[smallest].distance { smallest = left }
                if right < items.count, items[right].distance < items[smallest].distance { smallest = right }
                guard smallest != parent else { break }
                items.swapAt(parent, smallest)
                parent = smallest
            }
        }
        return (first.index, first.distance)
    }
}
