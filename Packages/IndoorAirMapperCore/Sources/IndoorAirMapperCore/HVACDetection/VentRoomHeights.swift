import Foundation
import simd

/// Task 142 (audit VENT-4, VENT-5, VENT-6): the floor under and the ceiling over a spot, for the vent search's room
/// rules. Until this task the rules had one floor height (the lowest floor corner) and one ceiling height (the highest
/// wall top) per room, so a diffuser in a lowered part of a ceiling, or a register on a raised part of a floor, was set
/// aside as on no surface of the room.
///
/// The sources, best first:
/// - The floor: RoomPlan's floors whose rectangle holds the spot seen from above (at their height there), then, for a
///   candidate that faces up, a floor part the mesh measured around it (`RoomLevelParts`), else the lowest floor.
/// - The ceiling: RoomPlan reports none, so the tops of the walls around the spot (the walls `VentWallPlan.ceiling`
///   looks at: where a lowered part meets a wall, that wall's top is its height), then, for a candidate that faces down,
///   a ceiling part the mesh measured around it, and always the highest wall top as before. A height counts as a ceiling
///   only `RoomLevelParts.lowestCeilingPartMeters` or more above the floor under it, so the top of a half wall is none.
struct VentRoomHeights: Sendable {
    /// Today's single heights: the lowest floor corner and the highest wall top.
    let lowestFloorY: Float
    let highestCeilingY: Float
    private let floors: [RoomSurface]
    private let plan: VentWallPlan
    private let parts: RoomLevelPartsIndex?

    init(lowestFloorY: Float, highestCeilingY: Float, floors: [RoomSurface], plan: VentWallPlan, parts: RoomLevelParts?) {
        self.lowestFloorY = lowestFloorY
        self.highestCeilingY = highestCeilingY
        self.floors = floors.filter { $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        self.plan = plan
        self.parts = RoomLevelPartsIndex(parts)
    }

    private var reach: Float { HVACDetectionConstants.roomSurfaceDistanceMeters }

    /// The floor under `point`: the highest floor that lies under it (no more than `roomSurfaceDistanceMeters` above
    /// it), the lowest floor when none does. `radius` is the candidate's own half size, `facesUp` whether the mesh may
    /// decide.
    func floorY(under point: SIMD3<Float>, radius: Float, facesUp: Bool) -> Float {
        var found = lowestFloorY
        let highest = point.y + reach
        for floor in floors {
            if let height = Self.height(of: floor, under: point), height <= highest { found = max(found, height) }
        }
        if facesUp, let parts,
           let part = parts.floorY(around: point, radius: radius, from: found, to: min(highest, lowestFloorY + RoomLevelParts.highestFloorPartMeters)) {
            found = max(found, part)
        }
        return found
    }

    /// The ceiling height within `roomSurfaceDistanceMeters` of `point`, the nearest one; nil when no ceiling the scan
    /// shows is there. `floorY` is the floor under it.
    func ceilingY(at point: SIMD3<Float>, radius: Float, facesDown: Bool, floorY: Float) -> Float? {
        var heights = [highestCeilingY]
        let lowest = floorY + RoomLevelParts.lowestCeilingPartMeters
        heights += plan.tops(near: SIMD2(point.x, point.z)).filter { $0 >= lowest }
        if facesDown, let parts {
            heights += parts.ceilingYs(around: point, radius: radius, from: max(lowest, point.y - reach), to: point.y + reach)
        }
        return heights.filter { abs($0 - point.y) <= reach }.min { abs($0 - point.y) < abs($1 - point.y) }
    }

    /// The height of a floor's plane straight under (or over) `point`, when its rectangle holds the point seen from above.
    private static func height(of floor: RoomSurface, under point: SIMD3<Float>) -> Float? {
        let normal = floor.worldNormal
        guard abs(normal.y) >= 0.5 else { return nil }
        let origin = floor.transform.position
        let y = origin.y - (normal.x * (point.x - origin.x) + normal.z * (point.z - origin.z)) / normal.y
        let local = floor.transform.simdMatrix.inverse * SIMD4<Float>(point.x, y, point.z, 1)
        guard abs(local.x) <= floor.dimensions.x / 2, abs(local.y) <= floor.dimensions.y / 2, y.isFinite else { return nil }
        return y
    }
}
