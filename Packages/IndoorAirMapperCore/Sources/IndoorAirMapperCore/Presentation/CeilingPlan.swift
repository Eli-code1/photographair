import Foundation
import simd

/// What the review draws of the ceiling while it is the target of a tap (task 45): the top edge of
/// the walls, a fine grid inside them, and which vents sit on it. RoomPlan reports no ceiling, so
/// it is the plane at `RoomGeometry.ceilingY` inside the walls seen from above.
public struct CeilingPlan: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var start: SIMD3<Float>
        public var end: SIMD3<Float>
    }

    /// Fine enough to judge a spot to a hand width, coarse enough to stay quiet in a large room.
    public static let gridSpacingMeters: Float = 0.5
    /// A vent this close to the ceiling height is drawn on the ceiling.
    public static let ventOnCeilingToleranceMeters: Float = 0.15
    /// Lines across a room 500 m wide. Past that the walls came from a damaged file, and the ceiling shows its outline
    /// only: a grid at every half meter of such a room was hundreds of thousands of lines for Review in 3D to draw.
    public static let maximumGridLinesPerAxis = 1_000

    public var y: Float
    public var outline: [Segment]
    public var grid: [Segment]
    public var ventIDs: [UUID]

    /// Nil without walls: there is then no ceiling height and nothing to draw.
    public static func plan(geometry: RoomGeometry, hvac: [HVACAnnotation]) -> CeilingPlan? {
        guard let y = geometry.ceilingY else { return nil }
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        let feet = walls.compactMap(\.planFoot)
        guard !feet.isEmpty else { return nil }
        let outline = feet.map { Segment(start: SIMD3($0.0.x, y, $0.0.y), end: SIMD3($0.1.x, y, $0.1.y)) }
        let inside = AirflowWallOutline(walls: walls)
        let grid = gridLines(feet: feet, inside: inside, y: y)
        // Task 55 (review B, minor 11): by height only. A vent that faces down well below the
        // ceiling (in a soffit) is not on the ceiling plane.
        let vents = hvac.filter { abs($0.transform.position.y - y) <= ventOnCeilingToleranceMeters }
        return CeilingPlan(y: y, outline: outline, grid: grid, ventIDs: vents.map(\.id))
    }

    /// Lines at whole multiples of the spacing along world X and Z, so the grid of the ceiling
    /// lies on the same places as a grid of the floor would. Each line is cut where it crosses a
    /// wall, and the pieces whose middle is inside the walls are kept.
    private static func gridLines(feet: [(SIMD2<Float>, SIMD2<Float>)], inside: AirflowWallOutline, y: Float) -> [Segment] {
        let points = feet.flatMap { [$0.0, $0.1] }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minZ = points.map(\.y).min(), let maxZ = points.map(\.y).max() else { return [] }
        var result: [Segment] = []
        for axis in 0..<2 {
            // axis 0: lines of constant x running along z; axis 1: constant z along x.
            let (low, high) = axis == 0 ? (minX, maxX) : (minZ, maxZ)
            let margin = gridSpacingMeters * 0.1
            // Whole numbers of steps, counted as Int: far from the start a Float count plus one stays the same number.
            let first = (low / gridSpacingMeters).rounded(.up), end = (high / gridSpacingMeters).rounded(.up)
            guard abs(first) < 1e6, abs(end) < 1e6, end - first <= Float(maximumGridLinesPerAxis) else { continue }
            for k in Int(first)..<max(Int(first), Int(end)) {
                let value = Float(k) * gridSpacingMeters
                guard value > low + margin, value < high - margin else { continue }
                let crossings = feet.compactMap { crossing(of: $0, at: value, axis: axis) }.sorted()
                for (a, b) in zip(crossings, crossings.dropFirst()) where b - a > margin {
                    let middle = (a + b) / 2
                    let probe = axis == 0 ? SIMD3<Float>(value, y, middle) : SIMD3<Float>(middle, y, value)
                    guard inside.contains(probe) else { continue }
                    result.append(axis == 0
                        ? Segment(start: SIMD3(value, y, a), end: SIMD3(value, y, b))
                        : Segment(start: SIMD3(a, y, value), end: SIMD3(b, y, value)))
                }
            }
        }
        return result
    }

    /// Where the wall foot crosses the line (x = value for axis 0, z = value for axis 1), as the
    /// other coordinate. Nil when it does not cross or runs along the line.
    private static func crossing(of segment: (SIMD2<Float>, SIMD2<Float>), at value: Float, axis: Int) -> Float? {
        let (a, b) = segment
        let (ua, ub) = axis == 0 ? (a.x, b.x) : (a.y, b.y)
        let (va, vb) = axis == 0 ? (a.y, b.y) : (a.x, b.x)
        guard abs(ub - ua) > 1e-6, min(ua, ub) <= value, value <= max(ua, ub) else { return nil }
        let share = (value - ua) / (ub - ua)
        return va + (vb - va) * share
    }
}

extension RoomSurface {
    /// The two lowest corners: where a wall stands on the floor, seen from above (x, z).
    var planFoot: (SIMD2<Float>, SIMD2<Float>)? {
        let corners = worldCorners.filter(SpatialMath.isFinite).sorted { $0.y < $1.y }
        guard corners.count == 4 else { return nil }
        let a = SIMD2(corners[0].x, corners[0].z), b = SIMD2(corners[1].x, corners[1].z)
        return simd_distance(a, b) > 1e-3 ? (a, b) : nil
    }
}
