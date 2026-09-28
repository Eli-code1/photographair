import Foundation
import simd

/// "Door 1", "Window 3": doors and windows numbered per room in the order met walking along the walls.
///
/// The order must not depend on the scan's world frame, which differs between scans of the same room,
/// nor on the order of surfaces in the file. So it is measured around the middle of the walls, starting
/// at the first corner of the longest wall (the lowest wall id among walls of the same length, since ids
/// do not change when the room turns), counterclockwise seen from above. Rooms that look the same after a
/// turn (a square room with doors in the same places on each side) are told apart only by the wall ids.
public enum OpeningNumbering {
    /// Walls within this many meters of each other count as the same length.
    static let lengthToleranceMeters: Float = 0.01
    /// Angles this close below a full turn count as the start, so a door right at the start never
    /// jumps from first to last by rounding.
    static let angleToleranceRadians: Float = 1e-3

    public static func names(in geometry: RoomGeometry?, annotations: RoomAnnotations) -> [UUID: String] {
        guard let geometry else { return [:] }
        var names: [UUID: String] = [:]
        var counts: [SurfaceKind: Int] = [:]
        for surface in orderedSurfaces(in: geometry) {
            let number = (counts[surface.kind] ?? 0) + 1
            counts[surface.kind] = number
            let custom = annotations.openingDetails(for: surface.id)?.name.flatMap(OpeningStateLogEntry.cleanNote)
            names[surface.id] = custom ?? "\(surface.kind == .window ? "Window" : "Door") \(number)"
        }
        return names
    }

    /// Doors and windows in walking order.
    public static func orderedSurfaces(in geometry: RoomGeometry) -> [RoomSurface] {
        let openings = geometry.surfaces.filter { ($0.kind == .door || $0.kind == .window) && SpatialMath.isFinite($0.transform.position) }
        let walls = geometry.surfaces.filter { $0.kind == .wall && SpatialMath.isFinite($0.transform.position) }
        let centers = (walls.isEmpty ? openings : walls).map { flat($0.transform.position) }
        guard !centers.isEmpty else { return openings }
        let middle = centers.reduce(SIMD2<Float>(0, 0), +) / Float(centers.count)
        let start = startDirection(walls: walls, middle: middle)
        let keyed = openings.map { surface -> (surface: RoomSurface, angle: Float) in
            (surface, angle(from: start, to: flat(surface.transform.position) - middle))
        }
        return keyed.sorted { a, b in
            if abs(a.angle - b.angle) > angleToleranceRadians { return a.angle < b.angle }
            return a.surface.id.uuidString < b.surface.id.uuidString
        }.map(\.surface)
    }

    /// From the middle to the first corner of the longest wall. Without walls, straight along +X,
    /// which is as good as any: a room without walls has nothing to walk along.
    private static func startDirection(walls: [RoomSurface], middle: SIMD2<Float>) -> SIMD2<Float> {
        let longest = walls.max { a, b in
            if abs(a.dimensions.x - b.dimensions.x) > lengthToleranceMeters { return a.dimensions.x < b.dimensions.x }
            return a.id.uuidString > b.id.uuidString
        }
        guard let longest, let corner = longest.worldCorners.first else { return SIMD2(1, 0) }
        let direction = flat(corner) - middle
        return simd_length(direction) > 1e-4 ? direction : SIMD2(1, 0)
    }

    /// Counterclockwise seen from above is a positive turn about +Y, which takes -Z toward -X.
    /// In (x, z) that is the negative of the usual 2D angle, 0 ..< 2 pi.
    private static func angle(from start: SIMD2<Float>, to direction: SIMD2<Float>) -> Float {
        let cross = start.x * direction.y - start.y * direction.x
        let dot = simd_dot(start, direction)
        var angle = -atan2(cross, dot)
        if angle < 0 { angle += 2 * .pi }
        if angle > 2 * .pi - angleToleranceRadians { angle = 0 }
        return angle
    }

    private static func flat(_ point: SIMD3<Float>) -> SIMD2<Float> { SIMD2(point.x, point.z) }
}
