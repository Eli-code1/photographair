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
///   one whose spot keeps the most room after a bad visit's turn about the room's middle comes first: more room to its
///   edges, and nearer the middle, where a turn moves a spot the least. Within a centimetre of that, the larger.
/// - A spot on the floor (a room with no tops) is only where the whole sensor fits clear of walls and furniture, and
///   where the guide's free floor lies within arm's reach. Of those, after the placement checks, the one with the most
///   room from walls and floor furniture, up to 30 cm.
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
    /// sensor on the green (`greenRooms` at least `needed`), the most room to the top's real edges, then the most room
    /// to the green's edge; ties go to the one nearest the middle of the tied points, then the first. Without a known
    /// surface, the most room to the green's edge, as before task 132. Nil when the sensor fits nowhere.
    static func deepest(_ candidates: [SIMD3<Float>], greenRooms: [Float], in patch: MonitorPlacementPatch, needed: Float) -> Int? {
        let fitting = candidates.indices.filter { greenRooms[$0] >= needed - 1e-4 }
        guard !fitting.isEmpty else { return nil }
        let real = fitting.map { roomToTheEdges(of: candidates[$0], in: patch) ?? greenRooms[$0] }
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

    /// The room a spot keeps after `badVisitTurnRadians` about the room's middle: its room to the top's edges less how
    /// far the turn moves it.
    public static func roomAfterABadTurn(roomMeters: Float, at point: SIMD3<Float>, middle: SIMD2<Float>?) -> Float {
        guard let middle else { return roomMeters }
        return roomMeters - simd_distance(SIMD2(point.x, point.z), middle) * tan(badVisitTurnRadians)
    }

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
    /// and its room from walls and floor furniture. The same idea as on a top: the placement checks first (the fewest
    /// rules broken), then the most room, counted up to `floorClearanceMeters` and alike within `sameRoomMeters`, then
    /// the least shortfall (the farthest from what it breaks, alike within a millimetre), then the first. So a floor
    /// spot is never a corner 5 cm from two walls when the floor has a point with more room, and it stops 30 cm out
    /// instead of walking into the middle of the room.
    static func floorPick(_ entries: [(broken: Int, shortfall: Double, clearance: Float)]) -> Int? {
        guard let fewest = entries.map(\.broken).min() else { return nil }
        let few = entries.indices.filter { entries[$0].broken == fewest }
        func room(_ index: Int) -> Float { min(entries[index].clearance, floorClearanceMeters) }
        let most = few.map(room).max() ?? 0
        let roomy = few.filter { room($0) >= most - sameRoomMeters }
        // Shortfalls within a millimetre are alike, so a floor's float noise never picks the point.
        let least = roomy.map { entries[$0].shortfall }.min() ?? 0
        return roomy.first { entries[$0].shortfall <= least + 1e-3 }
    }

    /// The floor of a room with no tops: where the guide's free floor lies, so a spot there can be reached.
    struct Floor {
        let pieces: [(SIMD2<Float>, SIMD2<Float>)]
        let closedPieces: [(SIMD2<Float>, SIMD2<Float>)]
        let footprints: [SensorSpotGuide.Footprint]
        /// The guide's free floor on its own grid: inside the floor, `wallClearanceMeters` from the walls and
        /// `tightFurnitureClearanceMeters` from furniture, as the route needs to stand there.
        let free: [SIMD2<Float>]

        init?(_ geometry: RoomGeometry) {
            guard let floorY = geometry.floorY else { return nil }
            let pieces = SensorSpotGuide.wallPieces(in: geometry)
            guard !pieces.isEmpty else { return nil }
            let footprints = SensorSpotGuide.footprints(in: geometry, floorY: floorY)
            self.pieces = pieces
            self.footprints = footprints
            closedPieces = SensorSpotGuide.closedWallPieces(pieces, geometry: geometry)
            let floors = geometry.surfaces.filter { $0.kind == .floor }.map(SensorSpotGuide.FloorRectangle.init)
            let corners = pieces.flatMap { [$0.0, $0.1] }
            let low = corners.reduce(SIMD2<Float>(repeating: .infinity)) { simd_min($0, $1) }
            let high = corners.reduce(SIMD2<Float>(repeating: -.infinity)) { simd_max($0, $1) }
            let cell = SensorSpotGuideConstants.cellMeters
            var free: [SIMD2<Float>] = []
            var z = low.y + cell / 2
            while z < high.y {
                var x = low.x + cell / 2
                while x < high.x {
                    let point = SIMD2(x, z)
                    if floors.isEmpty || floors.contains(where: { $0.contains(point) }),
                       pieces.allSatisfy({ SensorSpotGuide.distance(point, toSegment: $0) >= SensorSpotGuideConstants.wallClearanceMeters }),
                       footprints.allSatisfy({ $0.distance(to: point) >= SensorSpotGuideConstants.tightFurnitureClearanceMeters }) {
                        free.append(point)
                    }
                    x += cell
                }
                z += cell
            }
            self.free = free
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

        /// The guide's free floor lies within `reachMeters` of `point` with no wall between, so a person standing
        /// where the route ends can set the sensor there.
        func isWithinReach(_ point: SIMD3<Float>) -> Bool {
            let flat = SIMD2(point.x, point.z)
            let reach = SensorSpotGuideConstants.reachMeters
            return free.contains { stand in
                simd_distance(stand, flat) <= reach
                    && !closedPieces.contains { SensorSpotGuide.segmentsCross(stand, flat, $0.0, $0.1) }
            }
        }
    }
}
