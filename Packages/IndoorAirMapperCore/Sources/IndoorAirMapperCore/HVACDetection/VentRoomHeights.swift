import Foundation
import simd

/// Task 142 (audit VENT-4, VENT-5, VENT-6): the floor under and the ceiling over a spot, for the vent search's room
/// rules. Until this task the rules had one floor height (the lowest floor corner) and one ceiling height (the highest
/// wall top) per room, so a diffuser in a lowered part of a ceiling, or a register on a raised part of a floor, was set
/// aside as on no surface of the room.
///
/// Fix round 1 (review 1, C1 and C2):
/// - The floor RoomPlan shows (`roomPlanFloorY`): its floors whose rectangle holds the spot seen from above, at their
///   height there, else the lowest floor. The furniture rule and the door rule's floor band use this one only.
/// - The floor with the mesh (`floorY`): for a candidate that faces up, a floor part the mesh measured at the spot
///   counts as well, when it is at least `RoomLevelPartsIndex.smallestPartSquareMeters`, reaches a wall of the room (a
///   platform, a stage, a step and a landing adjoin a wall; a free-standing table doesn't), and is no top of a piece
///   of furniture RoomPlan saw.
/// - The ceiling: always the highest wall top, as before. Where the mesh measured a ceiling around a candidate that
///   faces down, a ceiling part the mesh measured there as well, and no wall top. Where it didn't (during the scan, a
///   room scanned before the file), the top of the nearest wall too, when the candidate's middle is within
///   `lowerCeilingWallReachMeters` of that wall's foot: a diffuser in a soffit sits next to the wall the soffit meets.
///   A RoomPlan wall cut short makes no ceiling anywhere else. Every height counts only
///   `RoomLevelParts.lowestCeilingPartMeters` or more above the floor under it.
struct VentRoomHeights: Sendable {
    /// How near the foot of the nearest wall a candidate must be for that wall's top to count as a lowered ceiling when
    /// the mesh measured none: the depth of a soffit over kitchen cabinets or a bulkhead along a wall (0.3 to 0.6 m).
    static let lowerCeilingWallReachMeters: Float = 0.6

    /// Today's single heights: the lowest floor corner and the highest wall top.
    let lowestFloorY: Float
    let highestCeilingY: Float
    private let floors: [RoomSurface]
    private let furniture: [RoomObject]
    private let plan: VentWallPlan
    private let parts: RoomLevelPartsIndex?

    init(lowestFloorY: Float, highestCeilingY: Float, floors: [RoomSurface], furniture: [RoomObject], plan: VentWallPlan, parts: RoomLevelParts?) {
        self.lowestFloorY = lowestFloorY
        self.highestCeilingY = highestCeilingY
        self.floors = floors.filter { $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        self.furniture = furniture
        self.plan = plan
        self.parts = RoomLevelPartsIndex(parts)
    }

    private var reach: Float { HVACDetectionConstants.roomSurfaceDistanceMeters }

    /// The highest of RoomPlan's floors under `point` (no more than `roomSurfaceDistanceMeters` above it), the lowest
    /// floor when none is.
    func roomPlanFloorY(under point: SIMD3<Float>) -> Float {
        var found = lowestFloorY
        for floor in floors {
            if let height = Self.height(of: floor, under: point), height <= point.y + reach { found = max(found, height) }
        }
        return found
    }

    /// The floor under `point` with the mesh's floor parts. `radius` is the candidate's own half size, `facesUp` whether
    /// the mesh may decide.
    func floorY(under point: SIMD3<Float>, radius: Float, facesUp: Bool) -> Float {
        let roomPlan = roomPlanFloorY(under: point)
        guard facesUp, let parts else { return roomPlan }
        let highest = min(point.y + reach, lowestFloorY + RoomLevelParts.highestFloorPartMeters)
        let platforms = parts.floorParts(around: point, radius: radius, from: roomPlan, to: highest).filter { part in
            reachesAWall(part) && !isAFurnitureTop(part)
        }
        return platforms.map(\.height).max().map { max($0, roomPlan) } ?? roomPlan
    }

    /// A cell of the part lies within a cell and `roomSurfaceDistanceMeters` of a wall's foot.
    private func reachesAWall(_ part: RoomLevelPartsIndex.Part) -> Bool {
        guard let parts else { return false }
        let near = parts.gridMeters + reach
        return part.cellMiddles.contains { plan.distance($0) <= near }
    }

    /// A cell of the part lies over the box of a piece of furniture, at its top.
    private func isAFurnitureTop(_ part: RoomLevelPartsIndex.Part) -> Bool {
        furniture.contains { object in
            let top = object.transform.position.y + object.dimensions.y / 2
            guard abs(part.height - top) <= HVACDetectionConstants.furnitureMarginMeters + RoomLevelPartsIndex.sameHeightMeters else { return false }
            let inverse = object.transform.simdMatrix.inverse
            return part.cellMiddles.contains { middle in
                let local = inverse * SIMD4<Float>(middle.x, top, middle.y, 1)
                return abs(local.x) <= object.dimensions.x / 2 && abs(local.z) <= object.dimensions.z / 2
            }
        }
    }

    /// The ceiling height within `roomSurfaceDistanceMeters` of `point`, the nearest one; nil when no ceiling the scan
    /// shows is there. `floorY` is the floor under it.
    func ceilingY(at point: SIMD3<Float>, radius: Float, facesDown: Bool, floorY: Float) -> Float? {
        var heights = [highestCeilingY]
        let lowest = floorY + RoomLevelParts.lowestCeilingPartMeters
        if facesDown, let parts, parts.measuredACeiling(around: point, radius: radius) {
            heights += parts.ceilingParts(around: point, radius: radius, from: max(lowest, point.y - reach), to: point.y + reach).map(\.height)
        } else if let nearest = plan.nearestTop(to: SIMD2(point.x, point.z)), nearest.distance <= Self.lowerCeilingWallReachMeters,
                  nearest.top >= lowest {
            heights.append(nearest.top)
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
