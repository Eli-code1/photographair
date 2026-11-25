import Foundation
import simd

/// Task 104 (the owner, build 97: "I struggled to find where the green box was. Maybe add animated chevrons that point
/// you through the directions to get to where the green box is if it's around a corner"). While the CO2 sensor is
/// placed and the green spot is off the screen, behind a wall, or far, the camera shows a small arrow at the screen's
/// edge toward it and chevrons on the floor along a walkable way there. This is the plan of that way: the room's floor
/// cut into cells, walls (with their doors and openings left open) and furniture blocked, and the shortest way through
/// the free cells, straightened where nothing is in between. Numbers are about people and rooms, not tuned to any
/// room. The camera doesn't draw it yet: the on-screen guide waits for its design (co2-placement-ar-design.md in the
/// task folder), and this is the rule it will read.
public enum SensorSpotGuideConstants {
    /// The floor plan's cells.
    public static let cellMeters: Float = 0.1
    /// About half a person's width: the way keeps this far from a wall, and still fits through a 0.7 m door.
    public static let wallClearanceMeters: Float = 0.2
    /// The way keeps this far from furniture.
    public static let furnitureClearanceMeters: Float = 0.1
    /// The way ends where the person can reach the spot: this far from it, seen from above.
    public static let reachMeters: Float = 0.7
    /// Furniture whose box starts this high above the floor (a wall cabinet) is walked under, not around.
    public static let overheadMeters: Float = 1.0
    /// Furniture lower than this (a step, a mat) is walked over.
    public static let walkedOverMeters: Float = 0.1
    /// Chevrons lie this far apart along the way, the first this far ahead of the person's feet.
    public static let chevronSpacingMeters: Float = 0.4
    public static let firstChevronMeters: Float = 0.5
    /// At most this many chevrons, the nearest first, so a long way stays calm.
    public static let maximumChevrons = 24
    /// Chevrons lie this far above the scanned floor, so the floor's live mesh doesn't hide them.
    public static let liftMeters: Float = 0.03
    /// The guide goes once the spot is on the screen with nothing in between and this close, seen from above.
    public static let nearMeters: Float = 2.0
    /// The edge arrow stays this far inside the screen's edge, in points.
    public static let edgeInsetPoints: Float = 44
    /// A door or opening opens the wall it lies in when its middle is this close to the wall's line.
    static let doorOnWallMeters: Float = 0.2
    /// A person can start up to this far from a free cell (standing close to a wall or a table).
    static let startSearchMeters: Float = 1.0
}

/// One chevron on the floor: where it lies, which way it points (seen from above, an angle from +x toward +z), and
/// how far along the way it is.
public struct SensorSpotChevron: Equatable, Sendable {
    public var position: SIMD3<Float>
    /// `atan2(z, x)` of the way's direction there.
    public var heading: Float
    public var distanceAlongMeters: Float
}

/// The way from the person to the spot, on the floor.
public struct SensorSpotWay: Equatable, Sendable {
    /// From the person's feet to where the spot can be reached, at the floor's height, corners only.
    public var points: [SIMD3<Float>]
    public var chevrons: [SensorSpotChevron]

    public var lengthMeters: Float {
        zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) }
    }
}

/// A small arrow at the screen's edge, pointing toward the spot.
public struct SensorSpotEdgeArrow: Equatable, Sendable {
    /// In the viewport's points, from its top left.
    public var position: SIMD2<Float>
    /// The arrow's direction on the screen, radians: 0 points right, a quarter turn points down.
    public var angle: Float
}

/// The floor plan of one room with its green spot, made once per placing visit, away from the main thread.
public struct SensorSpotGuide: Sendable {
    /// The spot the guide leads to: the middle of the best patch, or the one marked spot.
    public let target: SIMD3<Float>
    public let floorY: Float
    private let origin: SIMD2<Float>
    private let columns: Int
    private let rows: Int
    private let free: [Bool]
    /// The walls' feet with their doors and openings cut out, seen from above.
    private let wallPieces: [(SIMD2<Float>, SIMD2<Float>)]

    /// Nil without a scan, a floor height, or walls.
    public init?(geometry: RoomGeometry?, target: SIMD3<Float>) {
        guard let geometry, let floorY = geometry.floorY, SpatialMath.isFinite(target) else { return nil }
        let pieces = Self.wallPieces(in: geometry)
        guard !pieces.isEmpty else { return nil }
        self.target = target
        self.floorY = floorY
        wallPieces = pieces

        let floors = geometry.surfaces.filter { $0.kind == .floor }
        var low = SIMD2<Float>(target.x, target.z)
        var high = low
        for (a, b) in pieces {
            low = simd_min(low, simd_min(a, b))
            high = simd_max(high, simd_max(a, b))
        }
        for floor in floors {
            for corner in floor.worldCorners where SpatialMath.isFinite(corner) {
                low = simd_min(low, SIMD2(corner.x, corner.z))
                high = simd_max(high, SIMD2(corner.x, corner.z))
            }
        }
        let cell = SensorSpotGuideConstants.cellMeters
        origin = low - SIMD2(repeating: cell)
        columns = max(1, Int(((high.x - low.x) / cell).rounded(.up)) + 2)
        rows = max(1, Int(((high.y - low.y) / cell).rounded(.up)) + 2)

        let obstacles = Self.footprints(in: geometry, floorY: floorY)
        let floorTests = floors.map(Self.floorTest)
        var free = [Bool](repeating: false, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let point = origin + SIMD2(Float(column) + 0.5, Float(row) + 0.5) * cell
                if !floorTests.isEmpty, !floorTests.contains(where: { $0(point) }) { continue }
                if pieces.contains(where: { Self.distance(point, toSegment: $0) < SensorSpotGuideConstants.wallClearanceMeters }) { continue }
                if obstacles.contains(where: { $0.distance(to: point) < SensorSpotGuideConstants.furnitureClearanceMeters }) { continue }
                free[row * columns + column] = true
            }
        }
        self.free = free
    }

    /// The best patch's middle cell, or the marked spot. Nil when nothing is drawn.
    public static func target(of spots: MonitorPlacementSpots) -> SIMD3<Float>? {
        if let best = spots.best, !best.points.isEmpty {
            let middle = best.points.reduce(SIMD3<Float>(repeating: 0), +) / Float(best.points.count)
            return best.points.min { simd_distance($0, middle) < simd_distance($1, middle) }
        }
        return spots.fallback?.position
    }

    // MARK: - The way

    /// The way from `person` (the iPad, seen from above) to where the spot can be reached. Nil when the person
    /// already is there, or no way through the free floor was found.
    public func way(from person: SIMD3<Float>) -> SensorSpotWay? {
        guard SpatialMath.isFinite(person) else { return nil }
        let reach = SensorSpotGuideConstants.reachMeters
        let goal = SIMD2(target.x, target.z)
        let feet = SIMD2(person.x, person.z)
        guard simd_distance(feet, goal) > reach, let start = nearestFreeCell(to: feet) else { return nil }
        guard let cells = search(from: start, toward: goal, within: reach) ?? search(from: start, toward: goal, within: reach * 2) else { return nil }
        var path = [feet] + cells.map(center)
        path = straightened(path)
        let points = path.map { SIMD3($0.x, floorY, $0.y) }
        return SensorSpotWay(points: points, chevrons: chevrons(along: points))
    }

    /// Nothing blocks the straight line from `person` to the spot on the plan: no wall between them (a door or
    /// opening lets the view through).
    public func hasClearView(from person: SIMD3<Float>) -> Bool {
        let a = SIMD2(person.x, person.z)
        let b = SIMD2(target.x, target.z)
        return !wallPieces.contains { Self.segmentsCross(a, b, $0.0, $0.1) }
    }

    /// The chevrons and the line go once the spot is on the screen, nothing is between, and it is near.
    public func showsWay(from person: SIMD3<Float>, spotOnScreen: Bool) -> Bool {
        let near = simd_distance(SIMD2(person.x, person.z), SIMD2(target.x, target.z)) <= SensorSpotGuideConstants.nearMeters
        return !(spotOnScreen && near && hasClearView(from: person))
    }

    /// The spot projects inside the screen, in front of the camera.
    public func isOnScreen(camera: ViewCamera) -> Bool {
        guard let point = camera.project(target) else { return false }
        return point.x >= 0 && point.y >= 0 && point.x <= camera.viewportSize.x && point.y <= camera.viewportSize.y
    }

    /// The edge arrow toward the spot, nil while the spot is on the screen.
    public func edgeArrow(camera: ViewCamera) -> SensorSpotEdgeArrow? {
        Self.edgeArrow(toward: target, camera: camera)
    }

    public static func edgeArrow(toward target: SIMD3<Float>, camera: ViewCamera, inset: Float = SensorSpotGuideConstants.edgeInsetPoints) -> SensorSpotEdgeArrow? {
        let size = camera.viewportSize
        guard size.x > 2 * inset, size.y > 2 * inset, SpatialMath.isFinite(target) else { return nil }
        if let point = camera.project(target), point.x >= 0, point.y >= 0, point.x <= size.x, point.y <= size.y { return nil }
        let local = camera.cameraToWorld.inverse * SIMD4<Float>(target, 1)
        // On the screen x goes right and y down. Behind the camera the same sideways sense holds: a spot behind and to
        // the right is turned to by the right.
        var direction = SIMD2<Float>(local.x, -local.y)
        if local.z > 0 {
            // Behind: turn toward its side; straight behind, to the right.
            direction = abs(local.x) > 1e-3 ? SIMD2(local.x, 0.0) : SIMD2(1, 0)
        }
        guard simd_length(direction) > 1e-6, SpatialMath.isFinite(SIMD3(direction.x, direction.y, 0)) else { return nil }
        direction = simd_normalize(direction)
        let half = size / 2 - SIMD2(repeating: inset)
        let scaleX = abs(direction.x) > 1e-6 ? half.x / abs(direction.x) : .infinity
        let scaleY = abs(direction.y) > 1e-6 ? half.y / abs(direction.y) : .infinity
        let position = size / 2 + direction * min(scaleX, scaleY)
        return SensorSpotEdgeArrow(position: position, angle: atan2(direction.y, direction.x))
    }

    // MARK: - The plan

    private func index(_ cell: SIMD2<Int>) -> Int? {
        guard cell.x >= 0, cell.y >= 0, cell.x < columns, cell.y < rows else { return nil }
        return cell.y * columns + cell.x
    }

    private func isFree(_ cell: SIMD2<Int>) -> Bool {
        index(cell).map { free[$0] } ?? false
    }

    private func cell(of point: SIMD2<Float>) -> SIMD2<Int> {
        let local = (point - origin) / SensorSpotGuideConstants.cellMeters
        return SIMD2(Int(local.x.rounded(.down)), Int(local.y.rounded(.down)))
    }

    private func center(_ cell: SIMD2<Int>) -> SIMD2<Float> {
        origin + (SIMD2(Float(cell.x), Float(cell.y)) + 0.5) * SensorSpotGuideConstants.cellMeters
    }

    /// The person's own cell, or the nearest free one within `startSearchMeters`.
    private func nearestFreeCell(to point: SIMD2<Float>) -> SIMD2<Int>? {
        let own = cell(of: point)
        if isFree(own) { return own }
        let steps = Int((SensorSpotGuideConstants.startSearchMeters / SensorSpotGuideConstants.cellMeters).rounded(.up))
        var best: SIMD2<Int>?
        for dy in -steps...steps {
            for dx in -steps...steps {
                let candidate = own &+ SIMD2(dx, dy)
                guard isFree(candidate) else { continue }
                if best.map({ simd_distance(center(candidate), point) < simd_distance(center($0), point) }) ?? true { best = candidate }
            }
        }
        return best
    }

    /// A* over the free cells, eight ways, to the first cell within `reach` of `goal`.
    private func search(from start: SIMD2<Int>, toward goal: SIMD2<Float>, within reach: Float) -> [SIMD2<Int>]? {
        guard let startIndex = index(start) else { return nil }
        var cost = [Float](repeating: .infinity, count: free.count)
        var cameFrom = [Int](repeating: -1, count: free.count)
        var closed = [Bool](repeating: false, count: free.count)
        cost[startIndex] = 0
        var open = MinimumQueue()
        func estimate(_ cell: SIMD2<Int>) -> Float { max(0, simd_distance(center(cell), goal) - reach) }
        open.push(startIndex, priority: estimate(start))
        let steps: [(SIMD2<Int>, Float)] = [
            (SIMD2(1, 0), 1), (SIMD2(-1, 0), 1), (SIMD2(0, 1), 1), (SIMD2(0, -1), 1),
            (SIMD2(1, 1), 1.4142135), (SIMD2(1, -1), 1.4142135), (SIMD2(-1, 1), 1.4142135), (SIMD2(-1, -1), 1.4142135),
        ]
        while let current = open.pop() {
            guard !closed[current] else { continue }
            closed[current] = true
            let here = SIMD2(current % columns, current / columns)
            if simd_distance(center(here), goal) <= reach {
                var cells = [here]
                var walk = current
                while cameFrom[walk] >= 0 {
                    walk = cameFrom[walk]
                    cells.append(SIMD2(walk % columns, walk / columns))
                }
                return cells.reversed()
            }
            for (step, length) in steps {
                let next = here &+ step
                guard let nextIndex = index(next), free[nextIndex], !closed[nextIndex] else { continue }
                // A diagonal step never cuts the corner of a blocked cell.
                if step.x != 0, step.y != 0, !(isFree(here &+ SIMD2(step.x, 0)) && isFree(here &+ SIMD2(0, step.y))) { continue }
                let newCost = cost[current] + length * SensorSpotGuideConstants.cellMeters
                guard newCost < cost[nextIndex] else { continue }
                cost[nextIndex] = newCost
                cameFrom[nextIndex] = current
                open.push(nextIndex, priority: newCost + estimate(next))
            }
        }
        return nil
    }

    /// Corners only: from each point, on to the farthest later point that the straight line reaches over free cells.
    private func straightened(_ path: [SIMD2<Float>]) -> [SIMD2<Float>] {
        guard path.count > 2 else { return path }
        var result = [path[0]]
        var anchor = 0
        while anchor < path.count - 1 {
            var next = anchor + 1
            for later in stride(from: path.count - 1, to: anchor + 1, by: -1) where isClear(from: path[anchor], to: path[later]) {
                next = later
                break
            }
            result.append(path[next])
            anchor = next
        }
        return result
    }

    /// Every cell the straight line passes over is free (looked at every half cell). The first point may lie in a
    /// blocked cell (the person close to a wall); the line from it is judged from where it leaves that cell.
    private func isClear(from a: SIMD2<Float>, to b: SIMD2<Float>) -> Bool {
        let length = simd_distance(a, b)
        let count = max(1, Int((length / (SensorSpotGuideConstants.cellMeters / 2)).rounded(.up)))
        var leftTheStart = isFree(cell(of: a))
        for step in 0...count {
            let point = a + (b - a) * (Float(step) / Float(count))
            let here = cell(of: point)
            if isFree(here) {
                leftTheStart = true
            } else if leftTheStart || here != cell(of: a) {
                return false
            }
        }
        return !wallPieces.contains { Self.segmentsCross(a, b, $0.0, $0.1) }
    }

    private func chevrons(along points: [SIMD3<Float>]) -> [SensorSpotChevron] {
        let spacing = SensorSpotGuideConstants.chevronSpacingMeters
        var result: [SensorSpotChevron] = []
        var walked: Float = 0
        var nextAt = SensorSpotGuideConstants.firstChevronMeters
        for (a, b) in zip(points, points.dropFirst()) {
            let length = simd_distance(a, b)
            guard length > 1e-4 else { continue }
            let heading = atan2(b.z - a.z, b.x - a.x)
            while nextAt <= walked + length, result.count < SensorSpotGuideConstants.maximumChevrons {
                let point = a + (b - a) * ((nextAt - walked) / length)
                result.append(SensorSpotChevron(position: point + SIMD3(0, SensorSpotGuideConstants.liftMeters, 0), heading: heading, distanceAlongMeters: nextAt))
                nextAt += spacing
            }
            walked += length
        }
        return result
    }

    // MARK: - Walls and furniture

    /// Each wall's foot, with every door and opening in it cut out (a closed door still opens). Windows stay wall.
    static func wallPieces(in geometry: RoomGeometry) -> [(SIMD2<Float>, SIMD2<Float>)] {
        let gaps: [(center: SIMD2<Float>, along: SIMD2<Float>, half: Float)] = geometry.surfaces.compactMap { surface in
            guard surface.kind == .door || surface.kind == .opening else { return nil }
            let matrix = surface.transform.simdMatrix
            let x = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
            guard simd_length(x) > 1e-4, surface.dimensions.x.isFinite, surface.dimensions.x > 0 else { return nil }
            let position = surface.transform.position
            return (SIMD2(position.x, position.z), simd_normalize(x), abs(surface.dimensions.x) / 2)
        }
        var pieces: [(SIMD2<Float>, SIMD2<Float>)] = []
        for wall in geometry.surfaces where wall.kind == .wall {
            let corners = wall.worldCorners.filter(SpatialMath.isFinite)
            guard corners.count == 4 else { continue }
            let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            let length = simd_distance(foot[0], foot[1])
            guard length > 1e-3 else { continue }
            let along = (foot[1] - foot[0]) / length
            var cuts: [ClosedRange<Float>] = []
            for gap in gaps {
                let offset = gap.center - foot[0]
                let t = simd_dot(offset, along)
                let away = abs(offset.x * along.y - offset.y * along.x)
                guard away <= SensorSpotGuideConstants.doorOnWallMeters, abs(simd_dot(gap.along, along)) > 0.7,
                      t >= -gap.half, t <= length + gap.half else { continue }
                cuts.append(max(0, t - gap.half)...min(length, t + gap.half))
            }
            var start: Float = 0
            for cut in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if cut.lowerBound > start { pieces.append((foot[0] + along * start, foot[0] + along * cut.lowerBound)) }
                start = max(start, cut.upperBound)
            }
            if start < length { pieces.append((foot[0] + along * start, foot[1])) }
        }
        return pieces.filter { simd_distance($0.0, $0.1) > 1e-3 }
    }

    /// A piece of furniture seen from above: its box's footprint, turned as it is.
    struct Footprint {
        var center: SIMD2<Float>
        var axisX: SIMD2<Float>
        var axisZ: SIMD2<Float>
        var half: SIMD2<Float>

        func distance(to point: SIMD2<Float>) -> Float {
            let offset = point - center
            let local = SIMD2(abs(simd_dot(offset, axisX)), abs(simd_dot(offset, axisZ)))
            return simd_length(simd_max(local - half, SIMD2(repeating: 0)))
        }
    }

    /// What a person walks around: furniture standing on the floor, not a step or mat walked over, nor a cabinet
    /// high on a wall walked under.
    static func footprints(in geometry: RoomGeometry, floorY: Float) -> [Footprint] {
        geometry.objects.compactMap { object in
            let size = simd_abs(object.dimensions.simd)
            guard SpatialMath.isFinite(size), size.x > 0, size.z > 0,
                  MonitorPlacementCheck.seatCategory(of: object) != "stairs", size.y >= SensorSpotGuideConstants.walkedOverMeters else { return nil }
            let matrix = object.transform.simdMatrix
            let bottom = object.transform.position.y - size.y / 2
            guard bottom - floorY < SensorSpotGuideConstants.overheadMeters else { return nil }
            let x = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
            let z = SIMD2(matrix.columns.2.x, matrix.columns.2.z)
            guard simd_length(x) > 1e-4, simd_length(z) > 1e-4 else { return nil }
            let position = object.transform.position
            return Footprint(center: SIMD2(position.x, position.z), axisX: simd_normalize(x), axisZ: simd_normalize(z), half: SIMD2(size.x, size.z) / 2)
        }
    }

    /// Inside a scanned floor's rectangle, seen from above.
    private static func floorTest(_ floor: RoomSurface) -> @Sendable (SIMD2<Float>) -> Bool {
        let matrix = floor.transform.simdMatrix
        let inverse = matrix.inverse
        let halfX = abs(floor.dimensions.x) / 2 + SensorSpotGuideConstants.cellMeters
        let halfY = abs(floor.dimensions.y) / 2 + SensorSpotGuideConstants.cellMeters
        let y = floor.transform.position.y
        return { point in
            let local = inverse * SIMD4<Float>(point.x, y, point.y, 1)
            return abs(local.x) <= halfX && abs(local.y) <= halfY
        }
    }

    static func distance(_ point: SIMD2<Float>, toSegment segment: (SIMD2<Float>, SIMD2<Float>)) -> Float {
        let (a, b) = segment
        let ab = b - a
        let lengthSquared = simd_length_squared(ab)
        guard lengthSquared > 1e-9 else { return simd_distance(point, a) }
        let t = min(max(simd_dot(point - a, ab) / lengthSquared, 0), 1)
        return simd_distance(point, a + ab * t)
    }

    /// The two segments cross (touching at an end counts).
    static func segmentsCross(_ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ q1: SIMD2<Float>, _ q2: SIMD2<Float>) -> Bool {
        func side(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let d1 = side(q1, q2, p1), d2 = side(q1, q2, p2), d3 = side(p1, p2, q1), d4 = side(p1, p2, q2)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}

/// A small binary heap of cell indices by priority, lowest first.
private struct MinimumQueue {
    private var items: [(index: Int, priority: Float)] = []

    mutating func push(_ index: Int, priority: Float) {
        items.append((index, priority))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].priority < items[parent].priority else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> Int? {
        guard !items.isEmpty else { return nil }
        let top = items[0].index
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1, right = left + 1
                var smallest = parent
                if left < items.count, items[left].priority < items[smallest].priority { smallest = left }
                if right < items.count, items[right].priority < items[smallest].priority { smallest = right }
                guard smallest != parent else { break }
                items.swapAt(parent, smallest)
                parent = smallest
            }
        }
        return top
    }
}
