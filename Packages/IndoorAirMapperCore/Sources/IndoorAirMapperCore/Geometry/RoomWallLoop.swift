import Foundation
import simd

/// Audit H6: the room's walls joined end to end into one closed loop seen from above, and the floor area and
/// height they give. RoomPlan keeps one floor rectangle, which for an L shaped or turned room holds floor outside
/// the walls, so the volume follows the walls when they close.
///
/// Review of task 92, L2: `VentRoomModel.isClosed` (VentsMovedIn) has its own, stricter rule (15 cm, every wall end
/// meets exactly one other) because it moves vents onto walls and must not guess. Here a looser join (30 cm, nearest
/// end, corners where the wall lines cross) is enough: a wrong join can only make the area rough, never move anything,
/// and a loop that doesn't close, crosses itself or is far smaller than the floor falls back to the floor's rectangle.
struct RoomWallLoop: Equatable, Sendable {
    /// Two wall ends this close (seen from above) are one corner: RoomPlan's walls meet only roughly.
    static let joinMeters: Float = 0.3
    /// Walls whose tops differ by more than this have no single height: the volume takes their mean and is rough.
    static let heightSpreadMeters: Float = 0.1
    /// A wall under half the tallest wall's height above the floor is a half wall (a counter of 1.1 m in a 3 m room
    /// is one; the low side of a sloped ceiling, 2.4 m against 4 m, is not).
    static let halfWallShare: Float = 0.5
    /// A loop under this share of the floor's rectangle (or under `smallestAreaSquareMeters`) isn't trusted: a wall
    /// loop that small inside a scanned floor is walls of something in the room, not of the room.
    static let smallestShareOfTheFloor = 0.25
    static let smallestAreaSquareMeters = 1.0

    /// The floor area inside the loop, in square meters.
    var areaSquareMeters: Double

    /// The loop of `walls`, or nil when they don't make exactly one closed loop with every wall in it (a wall
    /// missing, a gap wider than `joinMeters`, or a wall standing inside the room).
    init?(walls: [RoomSurface]) {
        var feet: [(SIMD2<Float>, SIMD2<Float>)] = []
        for wall in walls {
            let corners = wall.worldCorners.filter(SpatialMath.isFinite)
            guard corners.count == 4 else { return nil }
            let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            // A wall shorter than a join (around a pillar) leaves a gap the join closes.
            guard simd_distance(foot[0], foot[1]) > Self.joinMeters else { continue }
            feet.append((foot[0], foot[1]))
        }
        guard feet.count >= 3 else { return nil }
        var unused = Array(feet.dropFirst())
        let start = feet[0].0
        var end = feet[0].1
        var corners: [SIMD2<Float>] = []
        var previous = feet[0]
        while !unused.isEmpty {
            let nearest = unused.indices.map { index -> (index: Int, flipped: Bool, distance: Float) in
                let segment = unused[index]
                let toFirst = simd_distance(end, segment.0)
                let toSecond = simd_distance(end, segment.1)
                return toFirst <= toSecond ? (index, false, toFirst) : (index, true, toSecond)
            }.min { $0.distance < $1.distance }
            guard let nearest, nearest.distance <= Self.joinMeters else { return nil }
            let segment = unused.remove(at: nearest.index)
            let (near, far) = nearest.flipped ? (segment.1, segment.0) : (segment.0, segment.1)
            corners.append(Self.corner(previous, (near, far)))
            previous = (near, far)
            end = far
        }
        guard simd_distance(end, start) <= Self.joinMeters else { return nil }
        corners.append(Self.corner(previous, feet[0]))
        // Review of task 92, L1: a wrong pick near a pillar can still close, crossed; its area means nothing.
        guard !Self.crossesItself(corners) else { return nil }
        // The shoelace formula, in doubles.
        var twice = 0.0
        for index in corners.indices {
            let a = corners[index], b = corners[(index + 1) % corners.count]
            twice += Double(a.x) * Double(b.y) - Double(b.x) * Double(a.y)
        }
        areaSquareMeters = abs(twice) / 2
    }

    /// Where two walls meet: their lines crossed, as walls that stop short of each other would; the middle of the
    /// two ends when they run nearly the same way or would cross far off.
    private static func corner(_ incoming: (SIMD2<Float>, SIMD2<Float>), _ outgoing: (SIMD2<Float>, SIMD2<Float>)) -> SIMD2<Float> {
        let middle = (incoming.1 + outgoing.0) / 2
        let a = incoming.1 - incoming.0, b = outgoing.1 - outgoing.0
        let denominator = a.x * b.y - a.y * b.x
        guard abs(denominator) > 1e-3 * simd_length(a) * simd_length(b) else { return middle }
        let offset = outgoing.0 - incoming.0
        let along = (offset.x * b.y - offset.y * b.x) / denominator
        let crossing = incoming.0 + along * a
        return simd_distance(crossing, middle) <= joinMeters ? crossing : middle
    }

    /// Two edges that aren't neighbors cross.
    static func crossesItself(_ corners: [SIMD2<Float>]) -> Bool {
        let count = corners.count
        guard count > 3 else { return false }
        func edge(_ index: Int) -> (SIMD2<Float>, SIMD2<Float>) { (corners[index], corners[(index + 1) % count]) }
        func side(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ point: SIMD2<Float>) -> Float {
            (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
        }
        for first in 0..<(count - 2) {
            for second in (first + 2)..<count where !(first == 0 && second == count - 1) {
                let (a, b) = edge(first), (c, d) = edge(second)
                if side(a, b, c) * side(a, b, d) < 0, side(c, d, a) * side(c, d, b) < 0 { return true }
            }
        }
        return false
    }

    /// The room's height for its volume, from the walls' tops above `floorY`: the tallest when they agree within
    /// `heightSpreadMeters`, otherwise their mean weighted by length (a sloped or stepped ceiling), marked rough.
    /// Nil without walls.
    static func height(walls: [RoomSurface], floorY: Float) -> (meters: Double, isRough: Bool)? {
        let measured: [(top: Float, length: Float)] = walls.compactMap { wall in
            let corners = wall.worldCorners.filter(SpatialMath.isFinite)
            guard let top = corners.map(\.y).max() else { return nil }
            let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            let length = foot.count == 2 ? simd_distance(foot[0], foot[1]) : 0
            return (top, length)
        }
        // Review of task 92, M4: a half wall (a counter, a low partition) is no part of the ceiling: walls under half
        // the tallest wall's height count for neither the mean nor the spread.
        guard let highest = measured.map(\.top).max() else { return nil }
        let fullWalls = measured.filter { $0.top - floorY >= halfWallShare * (highest - floorY) }
        guard let tallest = fullWalls.map(\.top).max(), let lowest = fullWalls.map(\.top).min() else { return nil }
        // Review of task 93, F2: a wall set aside (knee walls of an attic) means the height is a guess.
        let setAside = fullWalls.count < measured.count
        guard tallest - lowest > heightSpreadMeters else { return (Double(tallest - floorY), setAside) }
        let totalLength = fullWalls.reduce(0) { $0 + Double($1.length) }
        guard totalLength > 0 else { return (Double(tallest - floorY), true) }
        let mean = fullWalls.reduce(0) { $0 + Double($1.top - floorY) * Double($1.length) } / totalLength
        return (mean, true)
    }
}
