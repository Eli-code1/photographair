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
    /// Review 2, N1: the guide's own free floor (`SensorSpotGuide.freeFloor`, review 3: one copy of its rules) is
    /// filled once per room, so a floor point is only offered when free floor of the room's main region lies within
    /// arm's reach of it. The guide then confirms the pick. The main region must hold a circle
    /// `standingRoomMeters` across, clear of walls and furniture with its middle on the floor, where a person can
    /// stand; a floor narrower than that (a scan's 20 cm strip) gets no floor spot.
    struct Floor {
        let geometry: RoomGeometry
        let floorY: Float
        let pieces: [(SIMD2<Float>, SIMD2<Float>)]
        let footprints: [SensorSpotGuide.Footprint]
        let floors: [SensorSpotGuide.FloorRectangle]
        /// The room's guide, its spot at the walls' middle (only its free floor is used, which doesn't depend on it).
        let guide: SensorSpotGuide
        /// The main region of free floor; nil when there is none a person can stand in.
        let reached: GuideReachedFloor?
        /// Where a person comes into the room, on the floor plan: just inside each door or opening (`doorStepInMeters`)
        /// whose free floor is the main region; with none, the main region's cell nearest the room's middle (review 2,
        /// N2: the walls' middle can lie outside an L shaped room).
        let entrances: [SIMD2<Float>]

        init?(_ geometry: RoomGeometry) {
            guard let floorY = geometry.floorY else { return nil }
            let pieces = SensorSpotGuide.wallPieces(in: geometry)
            guard !pieces.isEmpty, let middle = MonitorPlacementRoom.middle(of: geometry),
                  let guide = SensorSpotGuide(geometry: geometry, target: SIMD3(middle.x, floorY, middle.y)) else { return nil }
            self.geometry = geometry
            self.floorY = floorY
            self.pieces = pieces
            self.guide = guide
            footprints = SensorSpotGuide.footprints(in: geometry, floorY: floorY)
            floors = geometry.surfaces.filter { $0.kind == .floor }.map(SensorSpotGuide.FloorRectangle.init)
            let free = guide.freeFloor()
            MonitorPlacementRoom.floorWork?.count(guides: 1, fills: 1)
            let walls = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
            func isInside(_ point: SIMD2<Float>) -> Bool { walls.contains(SIMD3(point.x, floorY, point.y)) }
            // How many cells of each region lie inside the walls.
            var insideSizes = [Int](repeating: 0, count: free.sizes.count)
            for region in free.sizes.indices {
                insideSizes[region] = guide.cellMiddles(ofRegion: region, in: free).filter(isInside).count
            }
            let step = SensorSpotGuideConstants.doorStepInMeters
            var doorStarts: [(point: SIMD2<Float>, region: Int)] = []
            for surface in geometry.surfaces where surface.kind == .door || surface.kind == .opening {
                let matrix = surface.transform.simdMatrix
                let along = SIMD2(matrix.columns.0.x, matrix.columns.0.z)
                guard simd_length(along) > 1e-4 else { continue }
                let unit = simd_normalize(along)
                let doorMiddle = SIMD2(surface.transform.position.x, surface.transform.position.z)
                for side in [SIMD2(-unit.y, unit.x), SIMD2(unit.y, -unit.x)] {
                    let inside = doorMiddle + side * step
                    guard isInside(inside), let region = guide.region(ofStart: inside, in: free) else { continue }
                    doorStarts.append((inside, region))
                }
            }
            // Review 2, m2: the main region holds the most door entrances, then the most of the room's floor; with no
            // door (N2), the region with the most free floor inside the walls.
            let main: Int?
            if !doorStarts.isEmpty {
                let counts = Dictionary(doorStarts.map { ($0.region, 1) }, uniquingKeysWith: +)
                main = counts.keys.max { lhs, rhs in
                    counts[lhs]! != counts[rhs]! ? counts[lhs]! < counts[rhs]! : (insideSizes[lhs], rhs) < (insideSizes[rhs], lhs)
                }
            } else {
                main = insideSizes.indices.filter { insideSizes[$0] > 0 }.max { insideSizes[$0] != insideSizes[$1] ? insideSizes[$0] < insideSizes[$1] : $0 > $1 }
            }
            // Review 3: no floor spot without room for a person to stand.
            guard let main, guide.hasRoomToStand(inRegion: main, of: free, radius: MonitorPlacementRoom.standingRoomMeters / 2) else {
                reached = nil
                entrances = []
                return
            }
            reached = guide.reachedFloor(region: main, of: free)
            if !doorStarts.isEmpty {
                entrances = doorStarts.filter { $0.region == main }.map(\.point)
            } else {
                entrances = guide.cellMiddles(ofRegion: main, in: free).min { simd_distance($0, middle) < simd_distance($1, middle) }.map { [$0] } ?? []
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
        /// between (`SensorSpotGuide.isWithinReach(of:from:)`). False when the room has no floor to stand on.
        func isNearReachedFloor(_ point: SIMD3<Float>) -> Bool {
            guard let reached else { return false }
            return guide.isWithinReach(of: SIMD2(point.x, point.z), from: reached)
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
            MonitorPlacementRoom.floorWork?.count(guides: 1)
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

    /// Before review 3: a floor spot needs floor where a person can stand to set the sensor down, in the free floor the
    /// route reaches: a circle this wide clear of walls and furniture, its middle on the scanned floor (medium: a
    /// person's stance is about 30 to 40 cm). Review 3, I1: measured to walls and furniture only, so a compact toilet
    /// room with 45 cm in front of the toilet, or a 50 cm hall, has it, and a scan's 20 cm strip of floor doesn't.
    public static let standingRoomMeters: Float = 0.4

    /// Review 2, N1: the guide confirms at most this many of the best floor points (medium: the fill and the guide walk
    /// the same free floor, so they nearly always agree); past that, the best point the fill kept is the spot.
    static let floorConfirmTries = 10

    /// Task 143: the costly steps of a floor search (a guide built, a fill of its free floor), counted while a test sets
    /// this, so the test bounds the work instead of the time a loaded Mac takes.
    @TaskLocal static var floorWork: FloorWork?

    final class FloorWork: @unchecked Sendable {
        private let lock = NSLock()
        private var counts = (guides: 0, fills: 0)
        var guides: Int { lock.withLock { counts.guides } }
        var fills: Int { lock.withLock { counts.fills } }
        func count(guides: Int = 0, fills: Int = 0) {
            lock.withLock { counts = (counts.guides + guides, counts.fills + fills) }
        }
    }
}
