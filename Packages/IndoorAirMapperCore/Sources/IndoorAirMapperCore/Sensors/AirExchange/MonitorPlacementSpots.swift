import Foundation
import simd

/// Task b91: one good patch for the CO2 sensor, the part of one furniture top where every rule of the check passes.
/// The owner (2026-11-08): "all of these will be table required so you wanna find a place to put it on a table".
public struct MonitorPlacementPatch: Equatable, Sendable {
    /// A flat rectangle lying on a top: centred on `transform`, turned as the top's furniture, `width` along its
    /// local x and `depth` along its local z, facing up.
    public struct Rectangle: Equatable, Sendable {
        public var transform: SpatialTransform
        public var width: Float
        public var depth: Float

        /// Over the rectangle, and no farther above or below it than `heightToleranceMeters`.
        public func contains(_ point: SIMD3<Float>, heightToleranceMeters: Float = MonitorPlacementSpots.heightToleranceMeters) -> Bool {
            let matrix = transform.simdMatrix
            guard SpatialMath.isFinite(point), abs(matrix.determinant) > 1e-9 else { return false }
            let local4 = matrix.inverse * SIMD4<Float>(point, 1)
            let edge: Float = 1e-5
            return abs(local4.x) <= width / 2 + edge && abs(local4.z) <= depth / 2 + edge && abs(local4.y) <= heightToleranceMeters
        }
    }

    /// The furniture the top belongs to.
    public var objectID: UUID
    /// The top's height in the room's scan (world y), where the check measures.
    public var topY: Float
    /// The patch's grid cells joined into as few rectangles as a row by row sweep gives, largest first.
    public var rectangles: [Rectangle]
    /// The middle of every grid cell of the patch, on the top: each one passes the check.
    public var points: [SIMD3<Float>]
    public var areaSquareMeters: Double
    /// Task b96: the patch's edge on the top (not lifted), as closed loops of corners in the room's scan: the outer
    /// edge first, then each hole (`MonitorSpotOutline.loops`). The camera runs its dashed line along these.
    public var outline: [[SIMD3<Float>]]
    /// The patch with the most room inside it, drawn a little stronger.
    public var isBest: Bool
    /// Review M1 of task 116: the top's own frame and the half size of its part `edgeMarginMeters` in from its edge.
    /// The green is cut at that line (`cut(_:)`), also when it is drawn again on the live top. Nil: not cut.
    public var inset: Inset? = nil
    /// Task 132: the top's real surface, as closed loops of corners on the top like `outline`: its whole box with every
    /// cell cut out where a sink or a stove is set into it or a thing stands on it. The spot on the green is the point
    /// with the most room to these edges (`MonitorPlacementRoom.deepest`). Nil: not known, so the room is measured to
    /// the green's own edge.
    public var topOutline: [[SIMD3<Float>]]? = nil
    /// Task 132: the green's place in the room's order, 0 for the best (`MonitorPlacementRoom.order`). Nil: not
    /// ranked, so the order goes by area.
    public var rank: Int? = nil

    public struct Inset: Equatable, Sendable {
        public var transform: SpatialTransform
        public var halfSize: SIMD2<Float>
    }

    /// Review M1 of task 116: the rectangle cut at the inset line, nil when nothing of it is left.
    func cut(_ rectangle: Rectangle) -> Rectangle? {
        guard let inset else { return rectangle }
        let top = inset.transform.simdMatrix
        guard abs(top.determinant) > 1e-9 else { return rectangle }
        let center = top.inverse * SIMD4<Float>(rectangle.transform.position, 1)
        let low = SIMD2(max(center.x - rectangle.width / 2, -inset.halfSize.x), max(center.z - rectangle.depth / 2, -inset.halfSize.y))
        let high = SIMD2(min(center.x + rectangle.width / 2, inset.halfSize.x), min(center.z + rectangle.depth / 2, inset.halfSize.y))
        guard high.x - low.x > 1e-4, high.y - low.y > 1e-4 else { return nil }
        let middle = top * SIMD4<Float>((low.x + high.x) / 2, center.y, (low.y + high.y) / 2, 1)
        var placed = rectangle.transform.simdMatrix
        placed.columns.3 = SIMD4(middle.x, rectangle.transform.position.y, middle.z, 1)
        guard let transform = try? SpatialTransform(validating: placed) else { return nil }
        return Rectangle(transform: transform, width: high.x - low.x, depth: high.y - low.y)
    }

    /// Review M1 of task 116: an outline corner moved onto the inset line when it lies outside it.
    func cut(_ corner: SIMD3<Float>) -> SIMD3<Float> {
        guard let inset else { return corner }
        let top = inset.transform.simdMatrix
        guard abs(top.determinant) > 1e-9 else { return corner }
        let local = top.inverse * SIMD4<Float>(corner, 1)
        let world = top * SIMD4<Float>(min(max(local.x, -inset.halfSize.x), inset.halfSize.x), local.y,
                                       min(max(local.z, -inset.halfSize.y), inset.halfSize.y), 1)
        return SIMD3(world.x, corner.y, world.z)
    }

    /// Review M1 of task 116: the patch with its rectangles and outline cut at `inset`, its area what is left.
    func cut(at inset: Inset) -> MonitorPlacementPatch {
        var patch = self
        patch.inset = inset
        patch.rectangles = rectangles.compactMap { patch.cut($0) }
        patch.outline = outline.map { loop in
            var cut: [SIMD3<Float>] = []
            for corner in loop.map({ patch.cut($0) }) where cut.last.map({ simd_distance($0, corner) > 1e-5 }) ?? true { cut.append(corner) }
            while cut.count > 1, simd_distance(cut[0], cut[cut.count - 1]) <= 1e-5 { cut.removeLast() }
            return cut
        }.filter { $0.count >= 3 }
        patch.areaSquareMeters = patch.rectangles.reduce(0) { $0 + Double($1.width * $1.depth) }
        return patch
    }
}

/// Task b91: where the CO2 sensor can go, as the camera draws it while the person places it. Every table, desk,
/// nightstand, dresser and other level furniture top (the categories the sampler guidance treats as a level top,
/// `PlacementCandidateGenerator.surfaceCategories`) is sampled on a grid, and every grid point runs
/// `MonitorPlacementCheck.check`, the same check the aim marker runs, so the green and the marker never disagree
/// at a grid point. The passing points of a top, joined where they touch, are one patch. When no top passes
/// anywhere, one spot is still marked: the point on a top (or, with no tops, on the floor) that breaks the fewest
/// rules, then the one farthest from what it breaks. Fix round 1: only tops a person can see from above and reach
/// count, from 0.5 m up to `highestTopMeters`; a higher top is never drawn and never chosen. Task 104: a part of a
/// top that a sink or a stove is set into is no surface, so green never floats over a basin; and a patch too small
/// for the sensor's footprint with 1.5 cm to spare is not offered.
public struct MonitorPlacementSpots: Equatable, Sendable {
    /// The spot marked when no top passes: the aim marker over it says "Best spot in this room".
    public struct Fallback: Equatable, Sendable {
        /// The chosen grid point.
        public var position: SIMD3<Float>
        /// The top it lies on; nil on the floor.
        public var objectID: UUID?
        /// The check at `position`: what it breaks.
        public var check: MonitorPlacementCheck
        /// What is drawn: a square of `fallbackSideMeters` (or the top, when that is smaller) holding the spot,
        /// kept on its top.
        public var rectangle: MonitorPlacementPatch.Rectangle

        /// The aim is over the drawn spot.
        public func contains(_ point: SIMD3<Float>) -> Bool { rectangle.contains(point) }

        /// Review 3 of task 132: false for a floor spot the guide's route didn't confirm (none of its few tries reached
        /// it), so the fill's best point was taken; the placing screen writes a recorder line for it.
        public var isConfirmedByTheGuide = true

        /// Task 122: the room has no tops, so the spot lies on the floor, where nothing green is drawn.
        public var isOnTheFloor: Bool { objectID == nil }
    }

    public private(set) var patches: [MonitorPlacementPatch]
    public private(set) var fallback: Fallback?

    /// Task 108: patches (and the marked spot on a top) not drawn yet because the live top under them isn't found yet
    /// (`MonitorSpotLiveTops.shown`). Review S2: a refused top doesn't count, it will never show. Zero for the spots as
    /// the scan finds them.
    public private(set) var waitingForTheirTop = 0

    public var best: MonitorPlacementPatch? { patches.first(where: \.isBest) }
    /// The camera draws something: a patch or the marked spot. Task 108: a patch with nothing to draw (its live top
    /// isn't found) doesn't count.
    public var isDrawn: Bool { patches.contains { !$0.rectangles.isEmpty } || fallback != nil }
    /// Task 108: the room has green, drawn or waiting for its live top, so the aim gets a check mark only on drawn
    /// green. Review S2: refused tops are no green; a room whose every top is refused judges the aim as a room
    /// without green.
    public var hasGreen: Bool { isDrawn || waitingForTheirTop > 0 }

    /// A grid cell is at most this wide along each side of a top: fine enough to follow a metre's curve.
    public static let gridSpacingMeters: Float = 0.05
    /// The floor is only looked at when the room has no tops; a coarser grid keeps a big room quick.
    public static let floorGridSpacingMeters: Float = 0.10
    /// The marked spot is a square a little bigger than a desk CO2 sensor, so it can be seen and aimed at.
    public static let fallbackSideMeters: Float = 0.2
    /// The aim counts as over a spot this far above or below it: a real top is seldom exactly where the scan put its
    /// box.
    public static let heightToleranceMeters: Float = 0.1
    /// Fix round 1 (the controller's ruling): the highest top the camera draws or picks a spot on, above the floor.
    /// Task 122 (the owner agreed): about the height of the iPad as a person holds it (the position check measures it
    /// 1.25 to 1.3 m over the floor), so the top is never seen from below: the iPad looks across it or down onto it, and
    /// the green on it can be seen and aimed at.
    /// Build 101 allowed 1.5 m, and in one room the guide led to a cabinet 1.45 m high, its top seen from below: its
    /// green couldn't be seen and its real top couldn't be read. A fact about people and furniture, not tuned to any
    /// room. The check itself still passes up to 2.2 m (a sensor held on a wall). The low end is the check's own 0.5 m.
    public static let highestTopMeters: Float = 1.25
    /// Fix round 1: two tops whose scanned boxes overlap within this height are one surface (tables pushed together,
    /// a box reported inside a table). Each cell is kept on the larger top only, so no green is drawn twice there.
    public static let sameTopHeightMeters: Float = 0.02
    /// Task 104: what lies in a top or is no top at all, so a cell of a top over it isn't a surface: a sink's basin
    /// (the scan reports it as a box of its own, flush with the counter), a stove's burners, and a toilet, a bathtub
    /// or a fireplace whose box reaches into a top. What stands under a top (a chair pushed under a table, a
    /// dishwasher under a counter) stays: the top over it is real.
    public static let notASurfaceCategories: Set<String> = ["sink", "stove", "toilet", "bathtub", "fireplace"]
    /// Task 104: such a thing takes a cell when it reaches this close under the top's height. Its box is at the top's
    /// height there, while a chair under a table stops lower.
    public static let setIntoTopMeters: Float = 0.02
    /// Fix round 1: the drawn green lies this far above the scanned top (moved here from the renderer, so it is
    /// tested), so the real table's live mesh doesn't hide it or make it flicker while occlusion is on.
    public static let drawingLiftMeters: Float = 0.02
    /// Review S1 of task 119, pinned in the review of task 122: the green's fill and dashed edge write no depth, so what
    /// is drawn after them on a table (`MonitorTableDrawOrder`) is never notched or hidden by them.
    public static let greenWritesDepth = false
    /// Task 116 (the owner, build 99: no green spot hanging off the table): the green keeps this far in from a top's
    /// edge, so the sensor stood anywhere on it (its middle where the aim meets the green) lies fully on the top with
    /// its 1.5 cm to spare: half its footprint and the margin. A cell of the grid counts only when all of it lies this
    /// far in, and the marked square stays this far in too. A fact about the sensor, not tuned to any room.
    public static let edgeMarginMeters: Float = CO2GuideConstants.sensorWidthMeters / 2 + CO2GuideConstants.footprintMarginMeters

    public init(patches: [MonitorPlacementPatch], fallback: Fallback?, waitingForTheirTop: Int = 0) {
        self.patches = patches
        self.fallback = fallback
        self.waitingForTheirTop = waitingForTheirTop
    }

    /// The good patches of the room, or the one fallback spot when there are none. Empty for a room without a scan.
    ///
    /// Review 2 of task 132, N1: `searchesTheFloor` false leaves out the floor spot of a room with no tops (the Room
    /// Scanned screen only asks whether there is green). The search stops, with no spots, once the task it runs in is
    /// cancelled.
    public static func find(geometry: RoomGeometry?, vents: [HVACAnnotation], searchesTheFloor: Bool = true) -> MonitorPlacementSpots {
        guard let geometry else { return MonitorPlacementSpots(patches: [], fallback: nil) }
        let walls = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        func judge(_ point: SIMD3<Float>) -> MonitorPlacementCheck {
            MonitorPlacementCheck.check(position: CodableVector3(point), statedHeightMeters: nil, geometry: geometry, vents: vents)
        }

        var patches: [MonitorPlacementPatch] = []
        var candidates: [(point: SIMD3<Float>, check: MonitorPlacementCheck, top: RoomObject)] = []
        let tops = reachableTops(in: geometry)
        for (index, grid) in tops.enumerated() {
            if Task.isCancelled { return MonitorPlacementSpots(patches: [], fallback: nil) }
            let object = grid.object
            let others = nearby(object, in: geometry)
            var passes = [Bool](repeating: false, count: grid.columns * grid.rows)
            // Task 132: the top's real surface, every cell but where a thing stands on it or a sink or stove is set in.
            var surface = Set<MonitorSpotOutline.Cell>()
            for row in 0..<grid.rows {
                for column in 0..<grid.columns {
                    // Task 116: a cell by the top's edge is never green (the sensor on it would hang over the edge); it
                    // can still lead to the room's marked spot, which is then moved in from the edge.
                    let inFromTheEdge = grid.isInFromTheEdge(column: column, row: row)
                    let point = grid.point(column: column, row: row)
                    guard SpatialMath.isFinite(point) else { continue }
                    let isFree = !isCovered(point, among: others) && !isSetIntoTheTop(point, among: others)
                    // Review 1, M3: a box reaching through its wall ends at the wall.
                    if isFree, walls.contains(point) { surface.insert(MonitorSpotOutline.Cell(column: column, row: row)) }
                    // Furniture the scan saw through a door is not in this room, a top under something standing
                    // on it is not free, and where two tops overlap at one height the larger one keeps the cell.
                    guard walls.contains(point), isFree, !isOnALargerTop(point, index: index, of: tops) else { continue }
                    let check = judge(point)
                    if check.verdict == .fine, inFromTheEdge {
                        passes[row * grid.columns + column] = true
                    } else {
                        candidates.append((point, check, object))
                    }
                }
            }
            // Task 104, the guide's first version: a patch must hold the sensor's footprint with its margin
            // (`MonitorPlacementTarget`); a smaller one isn't offered, and its cells, which pass every rule, can still
            // be the room's marked spot.
            // Review M1 of task 116: the green cut at the line 5 cm in from the top's edge, whatever its cells' size.
            let topOutline = MonitorSpotOutline.loops(of: surface).map { $0.map(grid.corner) }
            for var patch in grid.patches(passing: passes, objectID: object.id).map({ $0.cut(at: grid.inset) }) {
                patch.topOutline = topOutline
                if MonitorPlacementTarget.target(in: patch, index: patches.count) != nil {
                    patches.append(patch)
                } else {
                    candidates += patch.points.map { ($0, judge($0), object) }
                }
            }
        }

        // Task 132: area first, then, among greens of about one size, the spot with the most room after a bad visit's
        // turn about the worse of the room's middle and the scan's start (`MonitorPlacementRoom.order`).
        if !patches.isEmpty {
            let middle = MonitorPlacementRoom.middle(of: geometry)
            let entries = patches.indices.map { index -> (area: Double, room: Float) in
                guard let target = MonitorPlacementTarget.target(in: patches[index], index: index) else { return (patches[index].areaSquareMeters, -.infinity) }
                let room = MonitorPlacementRoom.roomToTheEdges(of: target.position, in: patches[index]) ?? target.roomMeters
                return (patches[index].areaSquareMeters, MonitorPlacementRoom.roomAfterABadTurn(roomMeters: room, at: target.position, pivots: (middle.map { [$0] } ?? []) + [MonitorPlacementRoom.scanStart]))
            }
            for (rank, index) in MonitorPlacementRoom.order(entries).enumerated() {
                patches[index].rank = rank
                patches[index].isBest = rank == 0
            }
            return MonitorPlacementSpots(patches: patches, fallback: nil)
        }

        // Task 116: the marked spot in from the top's edge, its square off any sink, stove or thing standing on the
        // top: smaller where it must be, and kept to the top's edge (not 5 cm in) only where nothing else fits, as
        // on a vanity whose sink leaves a 10 cm strip. A candidate whose square fits somewhere comes first.
        // Review 2 of task 132, m3 (the cost): each top's nearby furniture, worked out once.
        var nearbyByTop: [UUID: [RoomObject]] = [:]
        func others(of top: RoomObject) -> [RoomObject] {
            if let known = nearbyByTop[top.id] { return known }
            let found = nearby(top, in: geometry)
            nearbyByTop[top.id] = found
            return found
        }
        func markedSquare(_ candidate: (point: SIMD3<Float>, check: MonitorPlacementCheck, top: RoomObject))
            -> (point: SIMD3<Float>, rectangle: MonitorPlacementPatch.Rectangle, grid: TopGrid)? {
            guard let grid = TopGrid(candidate.top) else { return nil }
            let around = others(of: candidate.top)
            func isFree(_ point: SIMD3<Float>) -> Bool {
                !isCovered(point, among: around) && !isSetIntoTheTop(point, among: around)
            }
            var position = grid.inward(candidate.point)
            if !isFree(position) { position = candidate.point }
            for inset in [true, false] {
                for side in [MonitorPlacementSpots.fallbackSideMeters, 0.15, 0.1] {
                    guard let square = grid.square(around: position, side: side, inset: inset),
                          MonitorPlacementSpots.samples(of: square).allSatisfy(isFree) else { continue }
                    return (square.contains(position) ? position : square.transform.position, square, grid)
                }
            }
            return nil
        }
        // Task 132 (task 128's review): room for the sensor on every side, in from the square's edge. Review 1, I1, and
        // review 2, m1: where in its square the point goes is judged as on the floor (`MonitorPlacementRoom.floorPick`):
        // of the point, the point moved to 10 cm in from the top's edge and the square's middle, the fewest rules
        // broken, then 10 cm of room to the top's edge, then the farthest from what it breaks, then up to 30 cm of
        // room. So a point that passes every rule never moves onto a rule's wrong side, and room never costs distance
        // from a bed once the sensor has its 10 cm.
        func placed(_ point: SIMD3<Float>, check pointCheck: MonitorPlacementCheck?, in square: MonitorPlacementPatch.Rectangle, grid: TopGrid)
            -> (position: SIMD3<Float>, check: MonitorPlacementCheck, rectangle: MonitorPlacementPatch.Rectangle, room: Float) {
            var places: [SIMD3<Float>] = [point]
            let ten = grid.inward(point, margin: MonitorPlacementRoom.floorNearClearanceMeters)
            for other in [ten, square.transform.position] where square.contains(other) && !places.contains(where: { simd_distance($0, other) < 1e-3 }) {
                places.append(other)
            }
            // Review 2, m3: the check already made at the candidate's own point is reused.
            let checks = places.enumerated().map { index, place in index == 0 ? (pointCheck ?? judge(place)) : judge(place) }
            let entries = places.indices.map { index -> (broken: Int, shortfall: Double, clearance: Float) in
                let broken = brokenRules(checks[index])
                return (broken.count, broken.shortfallMeters, roomOnTheTop(places[index], grid: grid))
            }
            let index = MonitorPlacementRoom.floorPick(entries) ?? 0
            return (places[index], checks[index], square, entries[index].clearance)
        }
        // Each candidate is judged where it would be placed, so the choice sees what the spot really breaks.
        // Review 2: the room at a place on a top runs to the top's real edges: its own sides, and anything set into it
        // or standing on it (a sink beside a narrow strip, a lamp), seen from above.
        func roomOnTheTop(_ point: SIMD3<Float>, grid: TopGrid) -> Float {
            var room = grid.roomToTheEdge(point)
            let low = point.y - setIntoTopMeters, high = point.y + PlacementCandidateGenerator.coveredCheckHeightMeters
            for other in others(of: grid.object) {
                let size = simd_abs(other.dimensions.simd)
                let middle = other.transform.position.y
                guard middle - size.y / 2 <= high, middle + size.y / 2 >= low,
                      let footprint = SensorSpotGuide.footprint(of: other) else { continue }
                room = min(room, footprint.distance(to: SIMD2(point.x, point.z)))
            }
            return room
        }
        var fitting: [(top: RoomObject, marked: (position: SIMD3<Float>, check: MonitorPlacementCheck, rectangle: MonitorPlacementPatch.Rectangle, room: Float))] = []
        for candidate in candidates {
            if Task.isCancelled { return MonitorPlacementSpots(patches: [], fallback: nil) }
            guard let marked = markedSquare(candidate) else { continue }
            let pointCheck = simd_distance(marked.point, candidate.point) < 1e-5 ? candidate.check : nil
            fitting.append((candidate.top, placed(marked.point, check: pointCheck, in: marked.rectangle, grid: marked.grid)))
        }
        // Review 4 of task 132: the candidates are compared in the same order as the places in a square and the floor
        // (`floorPick`): the fewest rules broken, then 10 cm of room, then the farthest from what it breaks, then up to
        // 30 cm of room. So a spot squeezed between a sink and the top's edge loses to one with room.
        let fittingEntries = fitting.map { candidate -> (broken: Int, shortfall: Double, clearance: Float) in
            let broken = brokenRules(candidate.marked.check)
            return (broken.count, broken.shortfallMeters, candidate.marked.room)
        }
        if let index = MonitorPlacementRoom.floorPick(fittingEntries) {
            let pick = fitting[index]
            return MonitorPlacementSpots(patches: [], fallback: Fallback(position: pick.marked.position, objectID: pick.top.id,
                                                                         check: pick.marked.check, rectangle: pick.marked.rectangle))
        }
        if let index = leastBroken(candidates.map(\.check)) {
            let pick = candidates[index]
            let marked = TopGrid(pick.top).flatMap { grid in
                grid.square(around: pick.point, side: 0.1).map { placed(pick.point, check: pick.check, in: $0, grid: grid) }
            }
            return MonitorPlacementSpots(patches: [], fallback: marked.map {
                Fallback(position: $0.position, objectID: pick.top.id, check: $0.check, rectangle: $0.rectangle)
            })
        }
        // No tops: the floor. Task 132 (task 128's review: a floor spot in the 2 cm gap behind a wall hung sink, 1 and
        // 2 cm from two walls, where no one could reach and the sensor couldn't stand): only where the whole sensor
        // fits, in `floorPick`'s order. Review 2, N1: only near the free floor the guide's route reaches from the room's
        // entrances (one fill per room), and the guide itself confirms the pick, a few times at most; when it confirms
        // none, the best point the fill kept.
        guard searchesTheFloor, let room = MonitorPlacementRoom.Floor(geometry) else { return MonitorPlacementSpots(patches: [], fallback: nil) }
        let floor = floorPoints(in: geometry)
            .filter { room.sensorFits(at: $0.point) && room.isNearReachedFloor($0.point) }
            .map { (point: $0.point, check: judge($0.point), turn: $0.turn) }
        let entries = floor.map { point -> (broken: Int, shortfall: Double, clearance: Float) in
            let broken = brokenRules(point.check)
            return (broken.count, broken.shortfallMeters, room.clearance(at: point.point))
        }
        let best = MonitorPlacementRoom.floorPick(entries)
        var left = Array(floor.indices)
        var confirmed: Int?
        for _ in 0..<MonitorPlacementRoom.floorConfirmTries {
            if Task.isCancelled { return MonitorPlacementSpots(patches: [], fallback: nil) }
            guard let next = MonitorPlacementRoom.floorPick(left.map { entries[$0] }) else { break }
            if room.isReachable(floor[left[next]].point) { confirmed = left[next]; break }
            left.remove(at: next)
        }
        guard let index = confirmed ?? best else { return MonitorPlacementSpots(patches: [], fallback: nil) }
        let pick = floor[index]
        let side = fallbackSideMeters
        var matrix = pick.turn
        matrix.columns.3 = SIMD4(pick.point, 1)
        guard let transform = try? SpatialTransform(validating: matrix) else { return MonitorPlacementSpots(patches: [], fallback: nil) }
        return MonitorPlacementSpots(patches: [], fallback: Fallback(
            position: pick.point, objectID: nil, check: pick.check,
            rectangle: MonitorPlacementPatch.Rectangle(transform: transform, width: side, depth: side),
            isConfirmedByTheGuide: confirmed != nil
        ))
    }

    /// The middle of every grid cell of `object`'s top, row by row (along its local z), whatever rules they break.
    /// Empty for furniture that has no level top.
    public static func gridPoints(on object: RoomObject) -> [SIMD3<Float>] {
        guard isTop(object), let grid = TopGrid(object) else { return [] }
        return (0..<grid.rows).flatMap { row in (0..<grid.columns).map { grid.point(column: $0, row: row) } }
    }

    // MARK: The tops

    /// A level, rigid top that holds things, as the sampler guidance reads it, standing upright.
    static func isTop(_ object: RoomObject) -> Bool {
        PlacementCandidateGenerator.surfaceCategories.contains(MonitorPlacementCheck.seatCategory(of: object))
            && PlacementObjectGeometry.isUpright(object)
    }

    /// Fix round 1: the tops from 0.5 m up to `highestTopMeters` above the check's floor, in scan order. In a room
    /// without a floor no height is judged, as in the check, so every top counts.
    static func reachableTops(in geometry: RoomGeometry) -> [TopGrid] {
        let floorY = geometry.floorY
        return geometry.objects.compactMap { object in
            guard isTop(object), let grid = TopGrid(object) else { return nil }
            guard let floorY else { return grid }
            // To the millimetre: a scan's floor a hair under 0 must not push a 1.5 m top out.
            let height = ((grid.point(column: 0, row: 0).y - floorY) * 1000).rounded() / 1000
            guard height >= Float(MonitorPlacementCheck.headHeightMeters.lowerBound), height <= highestTopMeters else { return nil }
            return grid
        }
    }

    /// Fix round 1: the point lies on another reachable top at the same height (within `sameTopHeightMeters`)
    /// that is larger, or as large and earlier in the scan. That top keeps the cell.
    private static func isOnALargerTop(_ point: SIMD3<Float>, index: Int, of tops: [TopGrid]) -> Bool {
        let own = tops[index].area
        for (other, top) in tops.enumerated() where other != index {
            guard top.area > own || (top.area == own && other < index), top.holdsOnItsTop(point, within: sameTopHeightMeters) else { continue }
            return true
        }
        return false
    }

    /// Review 2 of task 132, m3 (the cost): the other furniture whose box could reach over `object`'s top, seen from
    /// above (their footprints' round bounds meet). Anything else can't stand on the top or be set into it, so the
    /// checks below look at these only.
    static func nearby(_ object: RoomObject, in geometry: RoomGeometry) -> [RoomObject] {
        let others = geometry.objects.filter { $0.id != object.id }
        guard let own = SensorSpotGuide.footprint(of: object) else { return others }
        let ownReach = simd_length(own.half)
        return others.filter { other in
            guard let footprint = SensorSpotGuide.footprint(of: other) else { return true }
            return simd_distance(footprint.center, own.center) <= ownReach + simd_length(footprint.half) + 0.01
        }
    }

    /// Just above the point lies inside another piece of furniture: something stands there.
    private static func isCovered(_ point: SIMD3<Float>, among others: [RoomObject]) -> Bool {
        let probe = point + SIMD3(0, PlacementCandidateGenerator.coveredCheckHeightMeters, 0)
        return others.contains { other in
            MonitorPlacementCheck.distance(from: probe, toBox: other.transform, size: other.dimensions.simd) == 0
        }
    }

    /// Task 104: a sink, a stove, a toilet, a bathtub or a fireplace takes this spot at the top's height, so the
    /// top has a hole or no surface here (`notASurfaceCategories`).
    private static func isSetIntoTheTop(_ point: SIMD3<Float>, among others: [RoomObject]) -> Bool {
        let probe = point - SIMD3(0, setIntoTopMeters, 0)
        return others.contains { other in
            notASurfaceCategories.contains(MonitorPlacementCheck.seatCategory(of: other))
                && MonitorPlacementCheck.distance(from: probe, toBox: other.transform, size: other.dimensions.simd) == 0
        }
    }

    /// The fewest rules broken, then the least shortfall (the farthest from what it breaks), then the first.
    private static func leastBroken(_ checks: [MonitorPlacementCheck]) -> Int? {
        var best: (index: Int, broken: Int, shortfall: Double)?
        for (index, check) in checks.enumerated() {
            let (broken, shortfall) = brokenRules(check)
            if let current = best, current.broken < broken || (current.broken == broken && current.shortfall <= shortfall) { continue }
            best = (index, broken, shortfall)
        }
        return best?.index
    }

    /// How many rules a check breaks, and by how many metres in all.
    static func brokenRules(_ check: MonitorPlacementCheck) -> (count: Int, shortfallMeters: Double) {
        guard case .advice(let advice) = check.verdict else { return (0, 0) }
        var count = 0
        var shortfall = 0.0
        for item in advice {
            switch item {
            case .fartherFromSeatOrBed:
                count += 1
                // Review 4 of task 132: from the nearest seat, toilets included, when the check knows it.
                shortfall += MonitorPlacementCheck.minimumFromPeopleMeters - (check.nearestSeatMeters ?? check.nearestSeatOrBedMeters ?? 0)
            case .raiseToHeadHeight:
                count += 1
                shortfall += MonitorPlacementCheck.headHeightMeters.lowerBound - (check.heightAboveFloorMeters ?? 0)
            case .lowerToHeadHeight:
                count += 1
                shortfall += (check.heightAboveFloorMeters ?? 0) - MonitorPlacementCheck.headHeightMeters.upperBound
            case .fartherFromWindowOrDoor:
                count += 1
                shortfall += MonitorPlacementCheck.minimumFromOpeningsMeters - (check.nearestWindowOrDoorMeters ?? 0)
            case .fartherFromSupplyVent:
                count += 1
                shortfall += MonitorPlacementCheck.minimumFromSupplyMeters - (check.nearestSupplyVentMeters ?? 0)
            case .unknown:
                continue
            }
        }
        return (count, shortfall)
    }

    // MARK: The floor

    /// Points on the scanned floor, inside the walls and not under furniture, each with the floor's turn about the
    /// vertical. Without a scanned floor, the walls' outline at the check's floor height.
    static func floorPoints(in geometry: RoomGeometry) -> [(point: SIMD3<Float>, turn: simd_float4x4)] {
        let walls = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        let spacing = floorGridSpacingMeters
        var points: [(point: SIMD3<Float>, turn: simd_float4x4)] = []
        func keep(_ point: SIMD3<Float>, turn: simd_float4x4) {
            guard SpatialMath.isFinite(point), walls.contains(point) else { return }
            let probe = point + SIMD3(0, PlacementCandidateGenerator.coveredCheckHeightMeters, 0)
            guard !geometry.objects.contains(where: { MonitorPlacementCheck.distance(from: probe, toBox: $0.transform, size: $0.dimensions.simd) == 0 }) else { return }
            points.append((point, turn))
        }
        let floors = geometry.surfaces.filter { $0.kind == .floor }
        for floor in floors {
            let matrix = floor.transform.simdMatrix
            let turn = levelTurn(alongX: SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z))
            // A floor's rectangle lies in its local x and y.
            // Fix round 2 of task 135: a floor with a size no room has gets no spots.
            let ys = cellMiddles(across: abs(floor.dimensions.y), spacing: spacing)
            let xs = cellMiddles(across: abs(floor.dimensions.x), spacing: spacing)
            guard xs.count * ys.count <= maximumGridCells else { continue }
            for y in ys {
                for x in xs {
                    let world = matrix * SIMD4<Float>(x, y, 0, 1)
                    keep(SIMD3(world.x, world.y, world.z), turn: turn)
                }
            }
        }
        if floors.isEmpty, let floorY = geometry.floorY {
            let feet = geometry.surfaces.filter { $0.kind == .wall }.flatMap(\.worldCorners).filter(SpatialMath.isFinite)
            guard let minX = feet.map(\.x).min(), let maxX = feet.map(\.x).max(),
                  let minZ = feet.map(\.z).min(), let maxZ = feet.map(\.z).max() else { return points }
            let zs = cellMiddles(across: maxZ - minZ, spacing: spacing)
            let xs = cellMiddles(across: maxX - minX, spacing: spacing)
            guard xs.count * zs.count <= maximumGridCells else { return points }
            for z in zs {
                for x in xs {
                    keep(SIMD3((minX + maxX) / 2 + x, floorY, (minZ + maxZ) / 2 + z), turn: matrix_identity_float4x4)
                }
            }
        }
        return points
    }

    /// A turn about the vertical that takes x to `alongX` laid level; none when that has no level part.
    private static func levelTurn(alongX: SIMD3<Float>) -> simd_float4x4 {
        let level = SIMD3<Float>(alongX.x, 0, alongX.z)
        guard SpatialMath.isFinite(level), simd_length(level) > 1e-6 else { return matrix_identity_float4x4 }
        let x = simd_normalize(level)
        let y = SIMD3<Float>(0, 1, 0)
        let z = simd_cross(x, y)
        return simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(0, 0, 0, 1))
    }

    /// Task 116: a rectangle's corners, the middles of its sides and its middle, on it.
    static func samples(of rectangle: MonitorPlacementPatch.Rectangle) -> [SIMD3<Float>] {
        let matrix = rectangle.transform.simdMatrix
        return [-1, 0, 1].flatMap { a in [-1, 0, 1].map { b -> SIMD3<Float> in
            let point = matrix * SIMD4<Float>(Float(a) * rectangle.width / 2 * 0.98, 0, Float(b) * rectangle.depth / 2 * 0.98, 1)
            return SIMD3(point.x, point.y, point.z)
        } }
    }

    /// The middles of equal cells no wider than `spacing` that tile a side of `length`, centred on 0.
    /// Task 135, fix round 2 (F4, the controller's decision): the spots as drawn with the green of `patches` left out
    /// (the guide refuses their spot: no room there for the whole sensor). The list keeps its places, as
    /// `MonitorSpotLiveTops.shown` does, so the targets' patches stay theirs. Placing there by hand still works.
    public func hiding(_ patches: Set<Int>) -> MonitorPlacementSpots {
        guard !patches.isEmpty else { return self }
        var hidden = self
        for index in patches where hidden.patches.indices.contains(index) {
            hidden.patches[index].rectangles = []
            hidden.patches[index].outline = []
        }
        return hidden
    }

    /// Task 135, fix round 2 (from task 143's store audit, pass 12): a saved room or top with a size no room has (a
    /// corrupt file) must not hang the spots or fill the memory. An axis of more than this many cells gets none (100 m
    /// of top at 5 cm, 200 m of floor at 10 cm), and a grid of more than `maximumGridCells` gets none (a top of 500 m^2
    /// at 5 cm, a floor of 50 by 50 m at 10 cm). Far past anything RoomPlan scans.
    static let maximumCellsPerAxis = 2_000
    static let maximumGridCells = 250_000

    static func cellMiddles(across length: Float, spacing: Float) -> [Float] {
        guard length.isFinite, length > 0, spacing.isFinite, spacing > 0 else { return [] }
        // Fix round 2 of task 135: no endless count from a size no room has.
        let cells = (length / spacing - 1e-4).rounded(.up)
        guard cells.isFinite, cells <= Float(maximumCellsPerAxis) else { return [] }
        let count = max(1, Int(cells))
        let cell = length / Float(count)
        return (0..<count).map { -length / 2 + (Float($0) + 0.5) * cell }
    }
}

/// One top cut into equal cells no wider than the grid spacing, in the furniture's own frame.
struct TopGrid {
    let object: RoomObject
    let matrix: simd_float4x4
    let size: SIMD3<Float>
    let columns: Int
    let rows: Int
    let cellWidth: Float
    let cellDepth: Float

    init?(_ object: RoomObject) {
        let size = simd_abs(object.dimensions.simd)
        guard SpatialMath.isFinite(size), size.x > 0, size.z > 0 else { return nil }
        let spacing = MonitorPlacementSpots.gridSpacingMeters
        self.object = object
        matrix = object.transform.simdMatrix
        self.size = size
        columns = MonitorPlacementSpots.cellMiddles(across: size.x, spacing: spacing).count
        rows = MonitorPlacementSpots.cellMiddles(across: size.z, spacing: spacing).count
        // Fix round 2 of task 135: a top with a size no furniture has gets no grid.
        guard columns > 0, rows > 0, columns * rows <= MonitorPlacementSpots.maximumGridCells else { return nil }
        cellWidth = size.x / Float(columns)
        cellDepth = size.z / Float(rows)
    }

    var area: Float { size.x * size.z }

    /// The point lies over this top, no farther above or below it than `tolerance`.
    func holdsOnItsTop(_ point: SIMD3<Float>, within tolerance: Float) -> Bool {
        let local4 = matrix.inverse * SIMD4<Float>(point, 1)
        return abs(local4.x) <= size.x / 2 && abs(local4.z) <= size.z / 2 && abs(local4.y - size.y / 2) <= tolerance
    }

    /// The local point on the top.
    private func local(x: Float, z: Float) -> SIMD3<Float> { SIMD3(x, size.y / 2, z) }

    private func world(_ local: SIMD3<Float>) -> SIMD3<Float> {
        let world = matrix * SIMD4<Float>(local, 1)
        return SIMD3(world.x, world.y, world.z)
    }

    /// Task b96: the corner of the grid where cell (c, r) has its near corner, on the top.
    func corner(_ corner: SIMD2<Int>) -> SIMD3<Float> {
        world(local(x: -size.x / 2 + Float(corner.x) * cellWidth, z: -size.z / 2 + Float(corner.y) * cellDepth))
    }

    func point(column: Int, row: Int) -> SIMD3<Float> {
        world(local(x: -size.x / 2 + (Float(column) + 0.5) * cellWidth, z: -size.z / 2 + (Float(row) + 0.5) * cellDepth))
    }

    /// A rectangle on the top centred on the local point, turned as the furniture.
    private func rectangle(centerX: Float, centerZ: Float, width: Float, depth: Float) -> MonitorPlacementPatch.Rectangle? {
        var placed = matrix
        placed.columns.3 = SIMD4(world(local(x: centerX, z: centerZ)), 1)
        guard let transform = try? SpatialTransform(validating: placed) else { return nil }
        return MonitorPlacementPatch.Rectangle(transform: transform, width: width, depth: depth)
    }

    /// Task 116, review M1: part of the cell (more than a millimetre) lies `edgeMarginMeters` or more in from the
    /// top's edge, so it can be green; the green is then cut at that line (`inset`).
    func isInFromTheEdge(column: Int, row: Int) -> Bool {
        let reach = MonitorPlacementSpots.edgeMarginMeters + 0.001
        return (min(Float(column), Float(columns - 1 - column)) + 1) * cellWidth > reach
            && (min(Float(row), Float(rows - 1 - row)) + 1) * cellDepth > reach
    }

    /// Review M1 of task 116: the part of the top `edgeMarginMeters` in from its edge.
    var inset: MonitorPlacementPatch.Inset {
        let margin = MonitorPlacementSpots.edgeMarginMeters
        return MonitorPlacementPatch.Inset(transform: object.transform,
                                           halfSize: simd_max(SIMD2(size.x, size.z) / 2 - SIMD2(repeating: margin), SIMD2(repeating: 0)))
    }

    /// Review 2 of task 132, m1: how far `point` lies in from the top's nearest side, seen from above.
    func roomToTheEdge(_ point: SIMD3<Float>) -> Float {
        let local4 = matrix.inverse * SIMD4<Float>(point, 1)
        return min(size.x / 2 - abs(local4.x), size.z / 2 - abs(local4.z))
    }

    /// Task 116: `point` moved in to `edgeMarginMeters` (or `margin`) from the top's edge, or to the top's middle line
    /// where the top is narrower than twice that.
    func inward(_ point: SIMD3<Float>, margin: Float = MonitorPlacementSpots.edgeMarginMeters) -> SIMD3<Float> {
        let local4 = matrix.inverse * SIMD4<Float>(point, 1)
        let reachX = max(size.x / 2 - margin, 0), reachZ = max(size.z / 2 - margin, 0)
        return world(local(x: min(max(local4.x, -reachX), reachX), z: min(max(local4.z, -reachZ), reachZ)))
    }

    /// The fallback's square holding `point`, kept on the top, `edgeMarginMeters` in from its edge (task 116) where
    /// the top is big enough for that.
    func square(around point: SIMD3<Float>, side: Float = MonitorPlacementSpots.fallbackSideMeters, inset: Bool = true) -> MonitorPlacementPatch.Rectangle? {
        let local4 = matrix.inverse * SIMD4<Float>(point, 1)
        let margin = inset ? MonitorPlacementSpots.edgeMarginMeters : 0
        let roomX = size.x - 2 * margin > 0 ? size.x - 2 * margin : size.x
        let roomZ = size.z - 2 * margin > 0 ? size.z - 2 * margin : size.z
        let width = min(side, roomX)
        let depth = min(side, roomZ)
        let x = min(max(local4.x, -roomX / 2 + width / 2), roomX / 2 - width / 2)
        let z = min(max(local4.z, -roomZ / 2 + depth / 2), roomZ / 2 - depth / 2)
        return rectangle(centerX: x, centerZ: z, width: width, depth: depth)
    }

    /// The passing cells, joined where they share a side, one patch each.
    func patches(passing: [Bool], objectID: UUID) -> [MonitorPlacementPatch] {
        var seen = [Bool](repeating: false, count: passing.count)
        var patches: [MonitorPlacementPatch] = []
        for start in passing.indices where passing[start] && !seen[start] {
            var cells: [Int] = []
            var queue = [start]
            seen[start] = true
            while let cell = queue.popLast() {
                cells.append(cell)
                let row = cell / columns
                let column = cell % columns
                for (r, c) in [(row - 1, column), (row + 1, column), (row, column - 1), (row, column + 1)]
                where r >= 0 && r < rows && c >= 0 && c < columns {
                    let next = r * columns + c
                    if passing[next] && !seen[next] {
                        seen[next] = true
                        queue.append(next)
                    }
                }
            }
            cells.sort()
            let rectangles = joined(Set(cells))
            let topY = point(column: cells[0] % columns, row: cells[0] / columns).y
            let loops = MonitorSpotOutline.loops(of: Set(cells.map { MonitorSpotOutline.Cell(column: $0 % columns, row: $0 / columns) }))
            patches.append(MonitorPlacementPatch(
                objectID: objectID, topY: topY, rectangles: rectangles,
                points: cells.map { point(column: $0 % columns, row: $0 / columns) },
                areaSquareMeters: Double(cells.count) * Double(cellWidth) * Double(cellDepth),
                outline: loops.map { $0.map(corner) }, isBest: false
            ))
        }
        return patches
    }

    /// Row by row: each run of cells along x, carried on to the next row while that row has the same run.
    private func joined(_ cells: Set<Int>) -> [MonitorPlacementPatch.Rectangle] {
        var open: [ClosedRange<Int>: (firstRow: Int, rows: Int)] = [:]
        var done: [(columns: ClosedRange<Int>, firstRow: Int, rows: Int)] = []
        for row in 0...rows {
            var runs: [ClosedRange<Int>] = []
            if row < rows {
                var column = 0
                while column < columns {
                    guard cells.contains(row * columns + column) else { column += 1; continue }
                    let first = column
                    while column + 1 < columns, cells.contains(row * columns + column + 1) { column += 1 }
                    runs.append(first...column)
                    column += 1
                }
            }
            for (run, span) in open where !runs.contains(run) {
                done.append((run, span.firstRow, span.rows))
                open[run] = nil
            }
            for run in runs {
                if let span = open[run] {
                    open[run] = (span.firstRow, span.rows + 1)
                } else {
                    open[run] = (row, 1)
                }
            }
        }
        // Largest first, then nearest the top's first corner, so the same top always gives the same list.
        done.sort { lhs, rhs in
            let left = lhs.columns.count * lhs.rows
            let right = rhs.columns.count * rhs.rows
            if left != right { return left > right }
            if lhs.firstRow != rhs.firstRow { return lhs.firstRow < rhs.firstRow }
            return lhs.columns.lowerBound < rhs.columns.lowerBound
        }
        return done.compactMap { span in
            let width = Float(span.columns.count) * cellWidth
            let depth = Float(span.rows) * cellDepth
            let centerX = -size.x / 2 + Float(span.columns.lowerBound) * cellWidth + width / 2
            let centerZ = -size.z / 2 + Float(span.firstRow) * cellDepth + depth / 2
            return rectangle(centerX: centerX, centerZ: centerZ, width: width, depth: depth)
        }
    }
}

/// Fix round 1: what the camera draws for one top (or the floor's marked spot), as one mesh: every rectangle of every
/// patch on that top, two triangles each, lifted `drawingLiftMeters` above the top and facing up. The renderer makes
/// one entity of it, so a top cut along a curve is still one entity.
public struct MonitorSpotDrawing: Equatable, Sendable {
    /// The top; nil for the marked spot on the floor.
    public var objectID: UUID?
    /// In the room's scan, where the check measures.
    public var positions: [SIMD3<Float>]
    /// Three indices into `positions` per triangle, counter-clockwise seen from above.
    public var triangles: [UInt32]
    /// One per triangle: drawn a little stronger (the best patch, or the marked spot).
    public var strong: [Bool]
}

extension MonitorPlacementSpots {
    /// One drawing per top that has a patch, in scan order, then the marked spot.
    public var drawings: [MonitorSpotDrawing] {
        var order: [UUID] = []
        var byTop: [UUID: MonitorSpotDrawing] = [:]
        // Task 108: a patch waiting for its live top has nothing to draw.
        for patch in patches where !patch.rectangles.isEmpty {
            if byTop[patch.objectID] == nil {
                order.append(patch.objectID)
                byTop[patch.objectID] = MonitorSpotDrawing(objectID: patch.objectID, positions: [], triangles: [], strong: [])
            }
            for rectangle in patch.rectangles {
                byTop[patch.objectID]?.add(rectangle, strong: patch.isBest)
            }
        }
        var drawings = order.compactMap { byTop[$0] }
        // Task 122 (the owner, build 101: "there was a green circle on the floor and I dont know why"): no green is
        // ever drawn on the floor. The marked spot of a room with no tops still leads the guide and its words.
        if let fallback, !fallback.isOnTheFloor {
            var drawing = MonitorSpotDrawing(objectID: fallback.objectID, positions: [], triangles: [], strong: [])
            drawing.add(fallback.rectangle, strong: true)
            drawings.append(drawing)
        }
        return drawings
    }
}

extension MonitorSpotDrawing {
    mutating func add(_ rectangle: MonitorPlacementPatch.Rectangle, strong isStrong: Bool) {
        let matrix = rectangle.transform.simdMatrix
        let halfWidth = rectangle.width / 2
        let halfDepth = rectangle.depth / 2
        let lift = SIMD3<Float>(0, MonitorPlacementSpots.drawingLiftMeters, 0)
        let first = UInt32(positions.count)
        // Seen from above: (-x, -z), (-x, +z), (+x, +z), (+x, -z), so both triangles face up.
        for (x, z) in [(-halfWidth, -halfDepth), (-halfWidth, halfDepth), (halfWidth, halfDepth), (halfWidth, -halfDepth)] {
            let world = matrix * SIMD4<Float>(x, 0, z, 1)
            positions.append(SIMD3(world.x, world.y, world.z) + lift)
        }
        triangles += [first, first + 1, first + 2, first, first + 2, first + 3]
        strong += [isStrong, isStrong]
    }
}
