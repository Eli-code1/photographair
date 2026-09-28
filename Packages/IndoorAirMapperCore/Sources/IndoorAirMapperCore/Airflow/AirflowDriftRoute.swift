import simd

/// The room seen from above as a coarse grid of cells inside its walls, shared by every drift route of one
/// estimate: which cells air can pass between (walls and closed bodies block), and how much room each cell has to
/// the nearest wall or closed body. Built once, so a route to any point is only a quick search over it.
struct AirflowDriftGrid: Sendable {
    let walls: AirflowSpace
    let origin: SIMD2<Float>
    let columns: Int
    let rows: Int
    let height: Float
    private let inside: [Bool]
    /// Distance from each cell's center to the nearest wall or closed body, seen from above.
    let clearance: [Float]
    /// Per cell, the cells air can pass to and the cost of the step, worked out once for every search.
    private let links: [[(neighbor: Int, length: Float, cost: Float)]]

    static let cell = AirflowConstants.driftRouteCellMeters

    /// Nil when the room has no walls to lay a grid in, or the grid would be unreasonably large.
    init?(space: AirflowSpace) {
        // Walls and closed bodies (a cabinet, a sofa) are what drift must go around; tables and chairs it passes
        // under and over, and the pathway itself meets their solid parts step by step.
        let walls = space.withClosedBodiesOnly
        let minimum = SIMD2(walls.bounds.minimum.x, walls.bounds.minimum.z)
        let extent = SIMD2(walls.bounds.maximum.x, walls.bounds.maximum.z) - minimum
        let columns = Int((extent.x / Self.cell).rounded(.up))
        let rows = Int((extent.y / Self.cell).rounded(.up))
        guard columns > 0, rows > 0, columns * rows <= AirflowConstants.maximumDriftRouteCells else { return nil }
        self.walls = walls
        self.origin = minimum
        self.columns = columns
        self.rows = rows
        self.height = (walls.bounds.minimum.y + walls.bounds.maximum.y) / 2
        let count = columns * rows
        let centers = (0..<count).map { index -> SIMD3<Float> in
            let point = minimum + (SIMD2(Float(index % columns), Float(index / columns)) + 0.5) * Self.cell
            return SIMD3(point.x, (walls.bounds.minimum.y + walls.bounds.maximum.y) / 2, point.y)
        }
        // A cell counts when its middle is inside the walls and not inside a closed body at the grid's height.
        let inside = centers.map { walls.isInsideWalls($0) && walls.isUsable($0) }
        // Each straight link is tested against the walls once. A diagonal is open only where both straight links
        // around it are, so no way cuts through the end of a wall.
        var eastOpen = Array(repeating: false, count: count)
        var southOpen = Array(repeating: false, count: count)
        for index in 0..<count where inside[index] {
            if index % columns + 1 < columns, inside[index + 1] {
                eastOpen[index] = walls.trace(from: centers[index], to: centers[index + 1]) == .clear
            }
            if index / columns + 1 < rows, inside[index + columns] {
                southOpen[index] = walls.trace(from: centers[index], to: centers[index + columns]) == .clear
            }
        }
        self.inside = inside
        let clearance = centers.map { space.clearanceFromAbove(at: $0) }
        self.clearance = clearance
        // A cell closer than `driftWallClearanceMeters` to a wall or a closed body costs more to pass, so ways run
        // over the free floor where the room allows it and come to a wall only where they must (at an outlet, or
        // through a narrow passage, which stays passable).
        let weight = clearance.map { room -> Float in
            let lack = max(0, AirflowConstants.driftWallClearanceMeters - room) / AirflowConstants.driftWallClearanceMeters
            return 1 + AirflowConstants.driftWallClearanceCost * lack * lack
        }
        var links = Array(repeating: [(neighbor: Int, length: Float, cost: Float)](), count: count)
        func straightOpen(_ index: Int, _ dx: Int, _ dz: Int) -> Bool {
            switch (dx, dz) {
            case (1, 0): return eastOpen[index]
            case (-1, 0): return index % columns > 0 && eastOpen[index - 1]
            case (0, 1): return southOpen[index]
            case (0, -1): return index / columns > 0 && southOpen[index - columns]
            default: return false
            }
        }
        for index in 0..<count where inside[index] {
            let column = index % columns
            let row = index / columns
            for dx in -1...1 {
                for dz in -1...1 where dx != 0 || dz != 0 {
                    let c = column + dx
                    let r = row + dz
                    guard c >= 0, c < columns, r >= 0, r < rows else { continue }
                    let neighbor = r * columns + c
                    guard inside[neighbor] else { continue }
                    // A diagonal is open only where both straight links around it are, so no way cuts a wall's end.
                    let open = dx == 0 || dz == 0 ? straightOpen(index, dx, dz)
                        : straightOpen(index, dx, 0) && straightOpen(index + dx, 0, dz) && straightOpen(index, 0, dz) && straightOpen(index + dz * columns, dx, 0)
                    guard open else { continue }
                    let length = Self.cell * ((dx != 0 && dz != 0) ? Float(2).squareRoot() : 1)
                    links[index].append((neighbor, length, length * weight[neighbor]))
                }
            }
        }
        self.links = links
    }

    func center(_ index: Int) -> SIMD3<Float> {
        let point = origin + (SIMD2(Float(index % columns), Float(index / columns)) + 0.5) * Self.cell
        return SIMD3(point.x, height, point.y)
    }

    func isInside(_ index: Int) -> Bool { inside[index] }

    /// True when the straight way from `a` to `b` is clear of walls and closed bodies and keeps
    /// `driftWallClearanceMeters` from them wherever the room has that room, except in the last stretch before `b`
    /// (an outlet is on a wall). A way that runs along a wall tells a reader the air avoids the room.
    func keepsOffWalls(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Bool {
        let flatStart = SIMD2(a.x, a.z)
        let flatEnd = SIMD2(b.x, b.z)
        let length = simd_distance(flatStart, flatEnd)
        var along = Self.cell
        while along < length - AirflowConstants.driftWallClearanceMeters {
            let flat = flatStart + (flatEnd - flatStart) * (along / length)
            if let cell = cellIndex(of: SIMD3(flat.x, height, flat.y)), inside[cell],
               clearance[cell] < AirflowConstants.driftWallClearanceMeters, hasRoomNear(cell) {
                return false
            }
            along += Self.cell
        }
        return walls.trace(from: a, to: b) == .clear
    }

    /// True when some cell next to `index` has the full clearance, so a way there could keep off the wall. False
    /// in a passage narrower than twice the clearance, which a way may pass along its middle.
    func hasRoomNear(_ index: Int) -> Bool {
        let column = index % columns
        let row = index / columns
        let reach = Int((AirflowConstants.driftWallClearanceMeters / Self.cell).rounded(.up))
        for dx in -reach...reach {
            for dz in -reach...reach {
                let c = column + dx
                let r = row + dz
                guard c >= 0, c < columns, r >= 0, r < rows else { continue }
                let neighbor = r * columns + c
                if inside[neighbor], clearance[neighbor] >= AirflowConstants.driftWallClearanceMeters { return true }
            }
        }
        return false
    }

    func cellIndex(of point: SIMD3<Float>) -> Int? {
        let column = Int(((point.x - origin.x) / Self.cell).rounded(.down))
        let row = Int(((point.z - origin.y) / Self.cell).rounded(.down))
        guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
        return row * columns + column
    }

    /// The cell `point` lies in when that cell is inside the walls, otherwise the nearest one that is: a point close
    /// to a wall can lie in a cell whose middle is outside it.
    func insideCell(of point: SIMD3<Float>) -> Int? {
        if let index = cellIndex(of: point), inside[index] { return index }
        return nearestInsideCell(to: point)
    }

    /// The cell inside the walls nearest to `point` seen from above, for a point on a wall such as an outlet.
    func nearestInsideCell(to point: SIMD3<Float>) -> Int? {
        let flat = SIMD2(point.x, point.z)
        return inside.indices.filter { inside[$0] }.min { a, b in
            simd_distance(SIMD2(center(a).x, center(a).z), flat) < simd_distance(SIMD2(center(b).x, center(b).z), flat)
        }
    }

    /// Length seen from above of the shortest way around the walls and closed bodies from `a` to `b`; nil where
    /// there is none.
    func shortestLength(from a: SIMD3<Float>, to b: SIMD3<Float>) -> Float? {
        guard let start = insideCell(of: a), let end = insideCell(of: b) else { return nil }
        let length = search(from: end, weighted: false).remaining[start]
        return length.isFinite ? length : nil
    }

    /// Cost of the cheapest way from every cell to `start`, and the next cell on it (Dijkstra over 8 neighbors).
    /// With `weighted` false the plain length of the way, without the extra cost near walls.
    func search(from start: Int, weighted: Bool = true) -> (remaining: [Float], next: [Int?]) {
        let count = columns * rows
        var remaining = Array(repeating: Float.infinity, count: count)
        var next = [Int?](repeating: nil, count: count)
        var done = Array(repeating: false, count: count)
        remaining[start] = 0
        var frontier = AirflowMinimumHeap()
        frontier.push(start, 0)
        while let (index, distance) = frontier.pop() {
            guard !done[index] else { continue }
            done[index] = true
            for link in links[index] where !done[link.neighbor] {
                let total = distance + (weighted ? link.cost : link.length)
                guard total < remaining[link.neighbor] else { continue }
                remaining[link.neighbor] = total
                next[link.neighbor] = index
                frontier.push(link.neighbor, total)
            }
        }
        return (remaining, next)
    }
}

/// The way general drift takes through the room to one point: a return or exhaust, or a way point on the free
/// floor that spreads the drift of a supply over the room. Air does not go through walls, and it does not stop
/// at the first wall between it and the outlet: it goes around, through the room. Where nothing stands between a
/// point and the target and the straight way keeps clear of walls, drift heads straight for it.
struct AirflowDriftRoute: Sendable {
    let target: SIMD3<Float>
    private let grid: AirflowDriftGrid
    private let next: [Int?]
    private let remaining: [Float]

    init?(to target: SIMD3<Float>, on grid: AirflowDriftGrid) {
        guard let start = grid.nearestInsideCell(to: target) else { return nil }
        self.target = target
        self.grid = grid
        (remaining, next) = grid.search(from: start)
    }

    /// A leg to a way point that `start` sees without a wall between: straight, with no search over the grid.
    /// Nil when a wall stands between, so the caller builds a full route instead.
    init?(straightFrom start: SIMD3<Float>, to target: SIMD3<Float>, on grid: AirflowDriftGrid) {
        guard grid.walls.trace(from: start, to: target) == .clear else { return nil }
        self.target = target
        self.grid = grid
        remaining = []
        next = []
    }

    /// The leg from `start` to `target`: straight where nothing stands between, a full route otherwise.
    static func leg(from start: SIMD3<Float>, to target: SIMD3<Float>, on grid: AirflowDriftGrid) -> AirflowDriftRoute? {
        AirflowDriftRoute(straightFrom: start, to: target, on: grid) ?? AirflowDriftRoute(to: target, on: grid)
    }

    /// Cost of the cheapest way from cell `index` to the target; infinity where there is none.
    func wayCost(from index: Int) -> Float { remaining.indices.contains(index) ? remaining[index] : .infinity }

    /// For one-off use: the grid is built for this route alone.
    init?(to target: SIMD3<Float>, in space: AirflowSpace) {
        guard let grid = AirflowDriftGrid(space: space) else { return nil }
        self.init(to: target, on: grid)
    }

    /// The direction of drift at `point`: straight for the target where no wall stands between, otherwise along the
    /// cheapest way around the walls, a few cells ahead so the pathway runs smoothly, rising or falling gradually to
    /// the target's height.
    func direction(from point: SIMD3<Float>) -> SIMD3<Float>? {
        guard isStraight(from: point) else { return aroundWalls(from: point) }
        return AirflowVents.unit(target - point)
    }

    /// True where no wall stands between `point` and the target. Drift then goes straight: lines through different
    /// way points fan in toward the outlet instead of joining one path. The way points are chosen so that their
    /// straight ways keep off the walls (`AirflowDriftGrid.keepsOffWalls`).
    func isStraight(from point: SIMD3<Float>) -> Bool {
        grid.walls.trace(from: point, to: target) == .clear
    }

    /// Along the cheapest way around the walls.
    func aroundWalls(from point: SIMD3<Float>) -> SIMD3<Float>? {
        guard let here = grid.insideCell(of: point), remaining.indices.contains(here), remaining[here].isFinite, next[here] != nil else {
            return AirflowVents.unit(target - point)
        }
        var ahead = here
        for _ in 0..<AirflowConstants.driftRouteLookaheadCells {
            guard let step = next[ahead] else { break }
            ahead = step
        }
        let aheadCenter = grid.center(ahead)
        let across = SIMD2(aheadCenter.x - point.x, aheadCenter.z - point.z)
        let acrossLength = simd_length(across)
        guard acrossLength > AirflowConstants.degenerateLength else { return AirflowVents.unit(target - point) }
        let flatLeft = simd_distance(SIMD2(aheadCenter.x, aheadCenter.z), SIMD2(target.x, target.z)) + acrossLength
        let rise = (target.y - point.y) * acrossLength / max(flatLeft, AirflowConstants.sinkClampDistanceMeters)
        return AirflowVents.unit(SIMD3(across.x, rise, across.y))
    }
}

/// A small binary heap of cell indices by cost, for the route search.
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
