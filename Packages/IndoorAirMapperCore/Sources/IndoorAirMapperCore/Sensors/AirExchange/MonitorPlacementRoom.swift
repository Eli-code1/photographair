import Foundation
import simd

/// Task 132 (the owner, build 102: "It looked like the green thing was way. way off the table"): CO2 sensor spots with
/// room for error, so the green and the sensor stay on the real top on a visit where the room is lined up a little
/// off. Three rules, each a fact about the sensor, people and the iPad's position error, not tuned to any room:
///
/// - The spot on a green is the point with the most room to its top's real edges (the edge of the top, a sink or a
///   stove set into it, a thing standing on it), among the points where the whole sensor fits on the green. Only
///   points that pass every placement check are on a green, so the deepest point still passes them.
/// - Area still chooses among the greens first. Among the greens at least half as large as the largest one left, the
///   one whose spot keeps the most room after a bad visit's turn comes first: more room to its edges, and nearer both
///   the room's middle and where the scan began, where a turn moves a spot the least. Within a centimetre of that, the
///   larger.
/// - A spot on the floor (a room with no tops) is only where the whole sensor fits clear of walls and furniture, and
///   where the guide's own route from the room's door ends within arm's reach. Of those: the fewest rules broken, then
///   10 cm of room from walls and floor furniture, then the farthest from what it breaks, then up to 30 cm of room.
public enum MonitorPlacementRoom {
    /// A bad visit's turn (medium): the room found again turned this much about the vertical and not corrected. The
    /// AR testing plan's build 102 log measured 2.3 degrees left uncorrected; "Position accuracy" allows 0.5 degrees
    /// before the app acts. Only the order of greens uses it, so its exact size matters little.
    public static let badVisitTurnRadians: Float = 2 * .pi / 180
    /// Greens count as close in size when the smaller is at least this share of the larger (medium: at half the size
    /// a green is still easy to see and aim at, and still holds the sensor many times over).
    public static let closeAreaShare: Double = 0.5
    /// Differences in room smaller than this don't count (medium: a centimetre, finer than a box of the scan).
    public static let sameRoomMeters: Float = 0.01
    /// Task 132, second part: a floor spot's room from walls and floor furniture counts up to this (medium: room for the
    /// sensor and a hand round it, without walking out into the room's path).
    public static let floorClearanceMeters: Float = 0.3
    /// Review 1, M2: room to a top's real edges counts up to this (medium: about a bad visit's error at a usual spot).
    public static let topRoomCapMeters: Float = 0.3
    /// Review 1, I3: a floor spot's first room from walls and floor furniture counts up to this (medium: the sensor and
    /// a hand round it).
    public static let floorNearClearanceMeters: Float = 0.1
    /// Two points are equally deep within this.
    static let tieMeters: Float = 0.001

    // MARK: - The spot within a green

    /// How far `point` is from its top's real edges, seen from above: the nearest edge of `topOutline` (the top with
    /// what is set into it or stands on it cut out). Nil when the patch doesn't know its top's surface.
    public static func roomToTheEdges(of point: SIMD3<Float>, in patch: MonitorPlacementPatch) -> Float? {
        guard let loops = patch.topOutline, !loops.isEmpty else { return nil }
        let flat = SIMD2(point.x, point.z)
        var nearest = Float.infinity
        for loop in loops where loop.count >= 2 {
            for index in loop.indices {
                let a = loop[index], b = loop[(index + 1) % loop.count]
                nearest = min(nearest, SensorSpotGuide.distance(flat, toSegment: (SIMD2(a.x, a.z), SIMD2(b.x, b.z))))
            }
        }
        return nearest.isFinite ? nearest : nil
    }

    /// Which of `candidates` the spot is (`MonitorPlacementTarget.target(in:index:)`): among those with room for the
    /// sensor on the green (`greenRooms` at least `needed`), the most room to the top's real edges, counted up to
    /// `topRoomCapMeters` (review 1, M2: past that, room on the green matters more than yet more top), then the most
    /// room to the green's edge; ties go to the one nearest the middle of the tied points, then the first. Without a
    /// known surface, the most room to the green's edge, as before task 132. Nil when the sensor fits nowhere.
    static func deepest(_ candidates: [SIMD3<Float>], greenRooms: [Float], in patch: MonitorPlacementPatch, needed: Float) -> Int? {
        let fitting = candidates.indices.filter { greenRooms[$0] >= needed - 1e-4 }
        guard !fitting.isEmpty else { return nil }
        let real = fitting.map { roomToTheEdges(of: candidates[$0], in: patch).map { min($0, topRoomCapMeters) } ?? greenRooms[$0] }
        let mostReal = real.max() ?? 0
        let deep = fitting.indices.filter { real[$0] >= mostReal - tieMeters }.map { fitting[$0] }
        let mostGreen = deep.map { greenRooms[$0] }.max() ?? 0
        let tied = deep.filter { greenRooms[$0] >= mostGreen - 1e-4 }
        let middle = tied.map { candidates[$0] }.reduce(SIMD3<Float>(repeating: 0), +) / Float(tied.count)
        return tied.min { simd_distance(candidates[$0], middle) < simd_distance(candidates[$1], middle) }
    }

    // MARK: - Choosing among greens

    /// The room's middle seen from above: the middle of its walls' feet, each wall counted by its length. The position
    /// check measures the walls all round, so a turn left uncorrected turns about here. Nil without walls.
    public static func middle(of geometry: RoomGeometry) -> SIMD2<Float>? {
        var sum = SIMD2<Float>(repeating: 0)
        var total: Float = 0
        for (a, b) in SensorSpotGuide.wallPieces(in: geometry) {
            let length = simd_distance(a, b)
            sum += (a + b) / 2 * length
            total += length
        }
        return total > 1e-3 ? sum / total : nil
    }

    /// The room a spot keeps after `badVisitTurnRadians` about the worse of `pivots` (review 1, M1: the room's middle,
    /// and where the scan began, which "Position accuracy" measures from): its room to the top's edges less how far the
    /// turn moves it.
    public static func roomAfterABadTurn(roomMeters: Float, at point: SIMD3<Float>, pivots: [SIMD2<Float>]) -> Float {
        let flat = SIMD2(point.x, point.z)
        guard let farthest = pivots.map({ simd_distance(flat, $0) }).max() else { return roomMeters }
        return roomMeters - farthest * tan(badVisitTurnRadians)
    }

    /// Where the scan began, on the floor plan: the origin of the scan's own numbers.
    public static let scanStart = SIMD2<Float>(0, 0)

    /// The order of greens, best first: of those left, the ones at least `closeAreaShare` as large as the largest;
    /// of those, the ones within `sameRoomMeters` of the most room after a bad turn; of those, the largest, then the
    /// first. Each entry is a green's area and its spot's room after a bad turn.
    public static func order(_ entries: [(area: Double, room: Float)]) -> [Int] {
        var left = Array(entries.indices)
        var order: [Int] = []
        while let largest = left.map({ entries[$0].area }).max() {
            let close = left.filter { entries[$0].area >= largest * closeAreaShare - 1e-12 }
            let most = close.map { entries[$0].room }.max() ?? 0
            let roomy = close.filter { entries[$0].room >= most - sameRoomMeters }
            guard let pick = roomy.min(by: { entries[$0].area != entries[$1].area ? entries[$0].area > entries[$1].area : $0 < $1 }) else { break }
            order.append(pick)
            left.removeAll { $0 == pick }
        }
        return order
    }

    /// `MonitorPlacementTarget.targets(of:)`: the targets in the greens' order as `MonitorPlacementSpots.find` ranked
    /// them (`MonitorPlacementPatch.rank`), the best first; greens without a rank after, by area, then in scan order.
    static func ordered(_ targets: [MonitorPlacementTarget], in spots: MonitorPlacementSpots) -> [MonitorPlacementTarget] {
        func rank(_ target: MonitorPlacementTarget) -> Int {
            target.patchIndex.flatMap { spots.patches.indices.contains($0) ? spots.patches[$0].rank : nil } ?? Int.max
        }
        return targets.enumerated().sorted { lhs, rhs in
            if lhs.element.isBest != rhs.element.isBest { return lhs.element.isBest }
            let left = rank(lhs.element), right = rank(rhs.element)
            if left != right { return left < right }
            if lhs.element.areaSquareMeters != rhs.element.areaSquareMeters { return lhs.element.areaSquareMeters > rhs.element.areaSquareMeters }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    // MARK: - The floor

    /// Which floor point is the spot, from each point's rules broken, its shortfall (`MonitorPlacementSpots.brokenRules`)
    /// and its room from walls and floor furniture. Review 1, I3 (the coordinator's order): the fewest rules broken;
    /// then room counted up to `floorNearClearanceMeters`, so the sensor and a hand fit and the arrows have room; then
    /// the least shortfall, the farthest from what it breaks (a sensor in a sleeper's breath reads the person, not the
    /// room); then room counted up to `floorClearanceMeters`, so it doesn't walk into the room's path; then the first.
    /// Room and shortfall differences under `sameRoomMeters` don't count.
    static func floorPick(_ entries: [(broken: Int, shortfall: Double, clearance: Float)]) -> Int? {
        guard let fewest = entries.map(\.broken).min() else { return nil }
        var left = entries.indices.filter { entries[$0].broken == fewest }
        func keepMost(_ value: (Int) -> Float) {
            let most = left.map(value).max() ?? 0
            left = left.filter { value($0) >= most - sameRoomMeters }
        }
        keepMost { min(entries[$0].clearance, floorNearClearanceMeters) }
        keepMost { -Float(entries[$0].shortfall) }
        keepMost { min(entries[$0].clearance, floorClearanceMeters) }
        return left.first
    }

    /// The floor of a room with no tops: where the sensor fits, and which floor the guide's route reaches.
    ///
    /// Review 2, N1: the guide's free floor is laid out once per room on the guide's own grid (`SensorSpotGuide`: cells
    /// of `cellMeters` from the box of the walls and the floors, open on the floor at `wallClearanceMeters` from the
    /// walls and `tightFurnitureClearanceMeters` from furniture, eight ways with no corner cut) and filled once, so a
    /// floor point is only offered when free floor of the room's main region lies within arm's reach of it. The guide
    /// itself then confirms the pick. (`SensorSpotGuide.swift` isn't changed, so the grid is laid out again here by the
    /// same rules, not read from the guide.)
    struct Floor {
        let geometry: RoomGeometry
        let floorY: Float
        let pieces: [(SIMD2<Float>, SIMD2<Float>)]
        let closedPieces: [(SIMD2<Float>, SIMD2<Float>)]
        let footprints: [SensorSpotGuide.Footprint]
        let floors: [SensorSpotGuide.FloorRectangle]
        let origin: SIMD2<Float>
        let columns: Int
        let rows: Int
        /// Each cell: in the main region of free floor, and how far its middle is from the nearest wall piece (closed
        /// gaps included), so a short line from it can't cross one.
        let reached: [Bool]
        let wallRoom: [Float]
        /// Review 2, N1 (the cost): how many reached cells lie in each cell's square of `reachMeters` around it, as a
        /// table of sums, so a floor point far from all reached floor is turned down at once.
        let reachedSums: [Int]
        /// Where a person comes into the room, on the floor plan: just inside each door or opening (`doorStepInMeters`)
        /// whose free floor is the main region; with none, the main region's cell nearest the room's middle (review 2,
        /// N2: the walls' middle can lie outside an L shaped room).
        let entrances: [SIMD2<Float>]

        init?(_ geometry: RoomGeometry) {
            guard let floorY = geometry.floorY else { return nil }
            let pieces = SensorSpotGuide.wallPieces(in: geometry)
            guard !pieces.isEmpty else { return nil }
            let closedPieces = SensorSpotGuide.closedWallPieces(pieces, geometry: geometry)
            let footprints = SensorSpotGuide.footprints(in: geometry, floorY: floorY)
            let floorSurfaces = geometry.surfaces.filter { $0.kind == .floor }
            let floors = floorSurfaces.map(SensorSpotGuide.FloorRectangle.init)
            self.geometry = geometry
            self.floorY = floorY
            self.pieces = pieces
            self.closedPieces = closedPieces
            self.footprints = footprints
            self.floors = floors

            // The guide's grid: the box of the walls and the floors' corners, a cell wider all round.
            var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
            for (a, b) in pieces {
                low = simd_min(low, simd_min(a, b))
                high = simd_max(high, simd_max(a, b))
            }
            for floor in floorSurfaces {
                for corner in floor.worldCorners where SpatialMath.isFinite(corner) {
                    low = simd_min(low, SIMD2(corner.x, corner.z))
                    high = simd_max(high, SIMD2(corner.x, corner.z))
                }
            }
            let cell = SensorSpotGuideConstants.cellMeters
            let origin = low - SIMD2(repeating: cell)
            let columns = max(1, Int(((high.x - low.x) / cell).rounded(.up)) + 2)
            let rows = max(1, Int(((high.y - low.y) / cell).rounded(.up)) + 2)
            self.origin = origin
            self.columns = columns
            self.rows = rows
            func center(_ c: Int, _ r: Int) -> SIMD2<Float> { origin + (SIMD2(Float(c), Float(r)) + 0.5) * cell }
            var open = [Bool](repeating: false, count: columns * rows)
            var wallRoom = [Float](repeating: 0, count: columns * rows)
            // `closedWallPieces` is the wall pieces, then the joins across real gaps at wall ends.
            let joins = closedPieces.dropFirst(pieces.count)
            for r in 0..<rows {
                for c in 0..<columns {
                    let point = center(c, r)
                    var wall = Float.infinity
                    for piece in pieces { wall = min(wall, SensorSpotGuide.distance(point, toSegment: piece)) }
                    var room = wall
                    for join in joins { room = min(room, SensorSpotGuide.distance(point, toSegment: join)) }
                    wallRoom[r * columns + c] = room
                    guard wall >= SensorSpotGuideConstants.wallClearanceMeters, floors.isEmpty || floors.contains(where: { $0.contains(point) }) else { continue }
                    var clear = true
                    for footprint in footprints where footprint.distance(to: point) < SensorSpotGuideConstants.tightFurnitureClearanceMeters {
                        clear = false
                        break
                    }
                    open[r * columns + c] = clear
                }
            }
            self.wallRoom = wallRoom

            // The regions of free floor, eight ways, no corner cut, as the guide's search walks.
            var region = [Int](repeating: -1, count: columns * rows)
            var sizes: [Int] = []
            var insideSizes: [Int] = []
            let walls = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
            for startIndex in open.indices where open[startIndex] && region[startIndex] < 0 {
                let label = sizes.count
                var size = 0, inside = 0
                var stack = [startIndex]
                region[startIndex] = label
                while let index = stack.popLast() {
                    size += 1
                    let c = index % columns, r = index / columns
                    let middle = center(c, r)
                    if walls.contains(SIMD3(middle.x, floorY, middle.y)) { inside += 1 }
                    for dr in -1...1 {
                        for dc in -1...1 where dr != 0 || dc != 0 {
                            let nc = c + dc, nr = r + dr
                            guard nc >= 0, nr >= 0, nc < columns, nr < rows else { continue }
                            let next = nr * columns + nc
                            guard open[next], region[next] < 0 else { continue }
                            if dc != 0, dr != 0, !(open[r * columns + nc] && open[nr * columns + c]) { continue }
                            region[next] = label
                            stack.append(next)
                        }
                    }
                }
                sizes.append(size)
                insideSizes.append(inside)
            }

            // The door entrances and the region each starts in: its own cell, or the nearest free one within
            // `startSearchMeters` with no wall between, as the guide starts a route.
            func startRegion(_ point: SIMD2<Float>) -> Int? {
                let own = SIMD2(Int(((point.x - origin.x) / cell).rounded(.down)), Int(((point.y - origin.y) / cell).rounded(.down)))
                let steps = Int((1.0 / cell).rounded(.up))
                var best: (distance: Float, label: Int)?
                for dr in -steps...steps {
                    for dc in -steps...steps {
                        let c = own.x + dc, r = own.y + dr
                        guard c >= 0, r >= 0, c < columns, r < rows, open[r * columns + c] else { continue }
                        let middle = center(c, r)
                        let distance = simd_distance(middle, point)
                        guard distance <= 1.0 + cell, best.map({ distance < $0.distance }) ?? true,
                              !closedPieces.contains(where: { SensorSpotGuide.segmentsCross(point, middle, $0.0, $0.1) }) else { continue }
                        best = (distance, region[r * columns + c])
                    }
                }
                return best?.label
            }
            let step = SensorSpotGuideConstants.doorStepInMeters
            var doorStarts: [(point: SIMD2<Float>, label: Int)] = []
            for surface in geometry.surfaces where surface.kind == .door || surface.kind == .opening {
                let matrix = surface.transform.simdMatrix
                let along = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
                guard simd_length(along) > 1e-4 else { continue }
                let unit = simd_normalize(along)
                let middle = SIMD2(surface.transform.position.x, surface.transform.position.z)
                for side in [SIMD2(-unit.y, unit.x), SIMD2(unit.y, -unit.x)] {
                    let inside = middle + side * step
                    guard walls.contains(SIMD3(inside.x, floorY, inside.y)), let label = startRegion(inside) else { continue }
                    doorStarts.append((inside, label))
                }
            }
            // Review 2, m2: the main region holds the most door entrances, then the most of the room's floor; with no
            // door (N2), the region with the most free floor inside the walls.
            let main: Int?
            if !doorStarts.isEmpty {
                let counts = Dictionary(doorStarts.map { ($0.label, 1) }, uniquingKeysWith: +)
                main = counts.keys.max { lhs, rhs in
                    counts[lhs]! != counts[rhs]! ? counts[lhs]! < counts[rhs]! : (insideSizes[lhs], rhs) < (insideSizes[rhs], lhs)
                }
            } else {
                main = insideSizes.indices.filter { insideSizes[$0] > 0 }.max { insideSizes[$0] != insideSizes[$1] ? insideSizes[$0] < insideSizes[$1] : $0 > $1 }
            }
            let reached = region.map { $0 >= 0 && $0 == main }
            self.reached = reached
            // The sums of reached cells over every rectangle from the grid's corner, (columns + 1) by (rows + 1).
            var sums = [Int](repeating: 0, count: (columns + 1) * (rows + 1))
            for r in 0..<rows {
                for c in 0..<columns {
                    sums[(r + 1) * (columns + 1) + c + 1] = (reached[r * columns + c] ? 1 : 0)
                        + sums[r * (columns + 1) + c + 1] + sums[(r + 1) * (columns + 1) + c] - sums[r * (columns + 1) + c]
                }
            }
            reachedSums = sums
            if let main, !doorStarts.isEmpty {
                entrances = doorStarts.filter { $0.label == main }.map(\.point)
            } else if let main {
                let aim = MonitorPlacementRoom.middle(of: geometry) ?? origin
                let cells = region.indices.filter { region[$0] == main }.map { center($0 % columns, $0 / columns) }
                entrances = cells.min { simd_distance($0, aim) < simd_distance($1, aim) }.map { [$0] } ?? []
            } else {
                entrances = []
            }
        }

        /// The whole sensor with its margin (`edgeMarginMeters`) fits at `point`, clear of every wall and every piece
        /// of furniture standing on the floor (a wall hung sink too).
        func sensorFits(at point: SIMD3<Float>) -> Bool {
            let flat = SIMD2(point.x, point.z)
            let margin = MonitorPlacementSpots.edgeMarginMeters - 1e-4
            return pieces.allSatisfy { SensorSpotGuide.distance(flat, toSegment: $0) >= margin }
                && footprints.allSatisfy { $0.distance(to: flat) >= margin }
        }

        /// How far `point` is from the nearest wall or piece of floor furniture, seen from above.
        func clearance(at point: SIMD3<Float>) -> Float {
            let flat = SIMD2(point.x, point.z)
            let wall = pieces.map { SensorSpotGuide.distance(flat, toSegment: $0) }.min() ?? .infinity
            let furniture = footprints.map { $0.distance(to: flat) }.min() ?? .infinity
            return min(wall, furniture)
        }

        /// Review 2, N1: a cell of the main region's free floor lies within `reachMeters` of `point` with no wall
        /// between, the guide's own test of where a person reaches the spot.
        func isNearReachedFloor(_ point: SIMD3<Float>) -> Bool {
            let flat = SIMD2(point.x, point.z)
            let cell = SensorSpotGuideConstants.cellMeters
            let reach = SensorSpotGuideConstants.reachMeters
            let own = SIMD2(Int(((flat.x - origin.x) / cell).rounded(.down)), Int(((flat.y - origin.y) / cell).rounded(.down)))
            let steps = Int((reach / cell).rounded(.up))
            // No reached cell in the square round it: turned down at once.
            let c0 = min(max(own.x - steps, 0), columns), c1 = min(max(own.x + steps + 1, 0), columns)
            let r0 = min(max(own.y - steps, 0), rows), r1 = min(max(own.y + steps + 1, 0), rows)
            let width = columns + 1
            guard reachedSums[r1 * width + c1] - reachedSums[r0 * width + c1] - reachedSums[r1 * width + c0] + reachedSums[r0 * width + c0] > 0 else { return false }
            // Nearest rings first, so a point on open floor answers at once.
            for ring in 0...steps {
                for dr in -ring...ring {
                    for dc in -ring...ring where max(abs(dr), abs(dc)) == ring {
                        let c = own.x + dc, r = own.y + dr
                        guard c >= 0, r >= 0, c < columns, r < rows else { continue }
                        let index = r * columns + c
                        guard reached[index] else { continue }
                        let middle = origin + (SIMD2(Float(c), Float(r)) + 0.5) * cell
                        let distance = simd_distance(middle, flat)
                        guard distance <= reach else { continue }
                        if distance < wallRoom[index] { return true }
                        if !closedPieces.contains(where: { SensorSpotGuide.segmentsCross(middle, flat, $0.0, $0.1) }) { return true }
                    }
                }
            }
            return false
        }

        /// A person can stand at `point` by the guide's own limits: on the floor, `wallClearanceMeters` from the walls
        /// and `tightFurnitureClearanceMeters` from furniture.
        func isFreeFloor(_ point: SIMD2<Float>) -> Bool {
            (floors.isEmpty || floors.contains { $0.contains(point) })
                && pieces.allSatisfy { SensorSpotGuide.distance(point, toSegment: $0) >= SensorSpotGuideConstants.wallClearanceMeters }
                && footprints.allSatisfy { $0.distance(to: point) >= SensorSpotGuideConstants.tightFurnitureClearanceMeters }
        }

        /// Review 1, I2: the guide itself, with `point` as its spot, leads a person from one of the room's entrances to
        /// within `reachMeters` of it through the free floor (no straight line past furniture, no end twice as far), or
        /// the person standing there on free floor already reaches it. So a pocket behind cabinets is never the spot.
        func isReachable(_ point: SIMD3<Float>) -> Bool {
            guard let guide = SensorSpotGuide(geometry: geometry, target: point) else { return false }
            let spot = SIMD2(point.x, point.z)
            let reach = SensorSpotGuideConstants.reachMeters + 1e-3
            return entrances.contains { entrance in
                let person = SIMD3(entrance.x, floorY + 1.3, entrance.y)
                guard let way = guide.way(from: person) else { return isFreeFloor(entrance) && guide.isWithinReach(person) }
                guard !way.isStraightLine, let end = way.points.last else { return false }
                return simd_distance(SIMD2(end.x, end.z), spot) <= reach
            }
        }
    }

    /// Review 2, N1: the guide confirms at most this many of the best floor points (medium: the fill and the guide walk
    /// the same free floor, so they nearly always agree); past that, the best point the fill kept is the spot.
    static let floorConfirmTries = 10
}
