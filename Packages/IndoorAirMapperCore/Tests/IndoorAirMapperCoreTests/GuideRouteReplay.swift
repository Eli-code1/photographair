import Foundation
import simd
@testable import IndoorAirMapperCore

/// Task 122, shared in task 128: the guide's route to one spot replayed from starts all over a room's floor (every
/// 20 cm inside the box of its walls, the iPad 1.3 m up), with what is drawn: the strip, its rounded corners and the
/// whole chevrons over 4 seconds. `GuideRoomReplayTests` (one room from `IAM_REPLAY_ROOM`) and `FrozenRoomChecksTests`
/// (every frozen room, check C1) both use it, so the two never judge a route differently.
struct GuideRouteReplay {
    /// The faults that fail a replay: a wall crossed, or a chevron drawn on a wall or on furniture.
    static let failingFaults = ["wayCrossesWall", "stepCrossesWall", "roundedCrossesWall", "drawnOverFurniture", "drawnOverAWall"]
    /// How far apart the starts lie.
    static let startSpacingMeters: Float = 0.2
    /// The iPad as a person holds it, above the floor.
    static let personHeightMeters: Float = 1.3
    /// The moments the chevrons are looked at, as they move along the strip.
    static let chevronSeconds: [Double] = [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5]
    /// A chevron point this close to a wall is drawn over it.
    static let onAWallMeters: Float = 0.005

    struct Result {
        var starts = 0
        /// How many starts showed each fault (a fault name may carry where it happened, `wayCrossesWall@[2]`).
        var faults: [String: Int] = [:]
        /// Review 1 of task 132: the starts outside the room's walls (the starts fill the box of the walls, so a turned
        /// or L shaped room has some), and their faults, already counted in `starts` and `faults`. From outside, with no
        /// door to start from, the guide's straight line toward the spot is what it is meant to do, not a fault.
        var startsOutside = 0
        var faultsOutside: [String: Int] = [:]
        /// The nearest any drawn chevron came to a wall, and to furniture other than the spot's top (0 when on it).
        var worstWallClearanceMeters: Float?
        var worstFurnitureClearanceMeters: Float?
        /// Review 1 of task 128, M6: the nearest a drawn chevron came to the spot's own top (0 when on it). Reported, not
        /// failed: the strip ends before the top, and the guide keeps chevrons off it.
        var worstOwnTopClearanceMeters: Float?
        /// The route's length from every start that has one.
        var routeMeters: [Float] = []
        /// The first few faulty starts of each kind, ready to print.
        var examples: [String] = []

        /// How many starts showed a fault that fails a replay.
        var failingCount: Int {
            GuideRouteReplay.failingFaults.reduce(0) { sum, fault in sum + count(of: fault) }
        }

        func count(of fault: String) -> Int {
            faults.filter { $0.key.hasPrefix(fault) }.values.reduce(0, +)
        }

        var meanRouteMeters: Float? {
            routeMeters.isEmpty ? nil : routeMeters.reduce(0, +) / Float(routeMeters.count)
        }
    }

    let geometry: RoomGeometry
    let floorY: Float
    let pieces: [(SIMD2<Float>, SIMD2<Float>)]

    init?(geometry: RoomGeometry) {
        guard let floorY = geometry.floorY else { return nil }
        self.geometry = geometry
        self.floorY = floorY
        pieces = SensorSpotGuide.wallPieces(in: geometry)
        guard !pieces.isEmpty else { return nil }
    }

    /// Where the replay starts: every `startSpacingMeters` over the box of the room's walls.
    var starts: [SIMD3<Float>] {
        let corners = pieces.flatMap { [$0.0, $0.1] }
        let low = corners.reduce(SIMD2<Float>(repeating: .infinity)) { simd_min($0, $1) }
        let high = corners.reduce(SIMD2<Float>(repeating: -.infinity)) { simd_max($0, $1) }
        var result: [SIMD3<Float>] = []
        for x in stride(from: low.x, through: high.x, by: Self.startSpacingMeters) {
            for z in stride(from: low.y, through: high.y, by: Self.startSpacingMeters) {
                result.append(SIMD3(x, floorY + Self.personHeightMeters, z))
            }
        }
        return result
    }

    /// The route to `target` from every start. Nil when the guide can't be made for this room.
    func replay(to target: MonitorPlacementTarget, examplesPerFault: Int = 4) -> Result? {
        guard let guide = SensorSpotGuide(geometry: geometry, target: target.position, targetObjectID: target.objectID) else { return nil }
        let others = SensorSpotGuide.footprints(in: geometry, floorY: floorY, except: target.objectID)
        let ownTop = target.objectID.flatMap { id in geometry.objects.first { $0.id == id } }.flatMap(SensorSpotGuide.footprint(of:))
        var result = Result()
        let walls = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        for person in starts {
            guard let way = guide.way(from: person) else { continue }
            result.starts += 1
            let outside = !walls.contains(SIMD3(person.x, floorY, person.z))
            if outside { result.startsOutside += 1 }
            result.routeMeters.append(way.lengthMeters)
            let strip = guide.stripPoints(for: way)
            let rounded = GuideRibbon.rounded(strip)
            var why: [String] = []
            let wayCross = Self.crossings(way.points, pieces: pieces)
            if !wayCross.isEmpty { why.append("wayCrossesWall@\(wayCross)") }
            if Self.crossings(strip, pieces: pieces).count > wayCross.count { why.append("stepCrossesWall") }
            if !Self.crossings(rounded, pieces: pieces).isEmpty, wayCross.isEmpty { why.append("roundedCrossesWall") }
            let wayThrough = Self.throughFurniture(way.points, footprints: others)
            let stripThrough = Self.throughFurniture(strip, footprints: others)
            if wayThrough { why.append("wayThroughFurniture") }
            if stripThrough, !wayThrough { why.append("stepThroughFurniture") }
            if Self.throughFurniture(rounded, footprints: others), !stripThrough { why.append("roundedThroughFurniture") }

            // What is drawn: the whole chevrons from just ahead of the feet, none on a blocked part.
            let trail = GuideChevronTrail(points: strip, blocked: guide.chevronBlockedMeters(along: strip))
            let drawn = SensorSpotWay(points: trail.points, chevrons: [])
            let from = GuideRibbon.startMeters(progressMeters: drawn.progress(of: person).meters, totalMeters: drawn.lengthMeters)
            var nearFurniture = false, nearWall = false
            for seconds in Self.chevronSeconds {
                for chevron in trail.chevrons(fromMeters: from, toMeters: trail.totalMeters, atSeconds: seconds) {
                    for point in Self.samples(of: chevron) {
                        let furniture = others.map { $0.distance(to: point) }.min() ?? .infinity
                        let wall = pieces.map { SensorSpotGuide.distance(point, toSegment: $0) }.min() ?? .infinity
                        if furniture <= 0 { nearFurniture = true }
                        if wall < Self.onAWallMeters { nearWall = true }
                        if furniture.isFinite { result.worstFurnitureClearanceMeters = min(result.worstFurnitureClearanceMeters ?? .infinity, furniture) }
                        if wall.isFinite { result.worstWallClearanceMeters = min(result.worstWallClearanceMeters ?? .infinity, wall) }
                        if let ownTop { result.worstOwnTopClearanceMeters = min(result.worstOwnTopClearanceMeters ?? .infinity, ownTop.distance(to: point)) }
                    }
                }
            }
            if way.isStraightLine { why.append("straightLine") }
            if let end = way.points.last, simd_distance(SIMD2(end.x, end.z), SIMD2(target.position.x, target.position.z)) > 1.2 {
                why.append("endsFarFromTheSpot")
            }
            if nearFurniture { why.append("drawnOverFurniture") }
            if nearWall { why.append("drawnOverAWall") }
            for reason in why {
                result.faults[reason, default: 0] += 1
                if outside { result.faultsOutside[reason, default: 0] += 1 }
            }
            if !why.isEmpty, (result.faults[why[0]] ?? 0) <= examplesPerFault {
                let line = way.points.map { String(format: "(%.2f,%.2f)", $0.x, $0.z) }.joined(separator: " ")
                result.examples.append("start (\(String(format: "%.1f,%.1f", person.x, person.z)))\(outside ? " outside" : "") \(why) door=\(way.startsAtADoor) way: \(line)")
            }
        }
        return result
    }

    /// A chevron's outline and inside, seen from above: 5 by 5 points over its length and width.
    static func samples(of chevron: GuideChevronTrail.Chevron) -> [SIMD2<Float>] {
        let along = SIMD2(chevron.heading.x, chevron.heading.z), across = SIMD2(-along.y, along.x)
        let middle = SIMD2(chevron.center.x, chevron.center.z)
        let steps: [Float] = [-1, -0.5, 0, 0.5, 1]
        return steps.flatMap { a in
            steps.map { b in
                middle + along * (a * GuideChevronTrail.lengthMeters / 2) + across * (b * GuideChevronTrail.widthMeters / 2)
            }
        }
    }

    /// The legs of `points` (seen from above) that cross a wall piece.
    static func crossings(_ points: [SIMD3<Float>], pieces: [(SIMD2<Float>, SIMD2<Float>)]) -> [Int] {
        zip(points, points.dropFirst()).enumerated().compactMap { index, pair in
            pieces.contains { SensorSpotGuide.segmentsCross(SIMD2(pair.0.x, pair.0.z), SIMD2(pair.1.x, pair.1.z), $0.0, $0.1) } ? index : nil
        }
    }

    /// A leg of `points` passes over furniture (looked at in 20 steps a leg).
    static func throughFurniture(_ points: [SIMD3<Float>], footprints: [SensorSpotGuide.Footprint]) -> Bool {
        zip(points, points.dropFirst()).contains { a, b in
            (0...20).contains { step in
                let p = a + (b - a) * (Float(step) / 20)
                return footprints.contains { $0.distance(to: SIMD2(p.x, p.z)) <= 0 }
            }
        }
    }
}
