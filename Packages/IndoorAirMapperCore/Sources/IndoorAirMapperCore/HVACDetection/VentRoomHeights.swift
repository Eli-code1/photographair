import Foundation
import simd

/// Task 142 (audit VENT-4, VENT-5, VENT-6): the floor under and the ceiling over a spot, for the vent search's room
/// rules. Until this task the rules had one floor height (the lowest floor corner) and one ceiling height (the highest
/// wall top) per room, so a diffuser in a lowered part of a ceiling, or a register on a raised part of a floor, was set
/// aside as on no surface of the room.
///
/// Fix round 1 (review 1, C1 and C2) and fix round 2 (review 2, N1 to N3 and M-a):
/// - The floor RoomPlan shows (`roomPlanFloorY`): its floors whose rectangle holds the spot seen from above, at their
///   height there, else the lowest floor. The furniture rule and the door rule's floor band use this one only.
/// - The floor with the mesh (`floorY`): for a candidate that faces up, a floor part the mesh measured at the spot
///   counts as well, when it is at least `RoomLevelPartsIndex.smallestPartSquareMeters`, reaches two walls of the room
///   (a platform, a stage or a step runs from wall to wall or fills a corner or an alcove; a bed or a table against one
///   wall doesn't), and is no top of a piece of furniture RoomPlan saw.
/// - The ceiling: always the highest wall top, as before. A ceiling part the mesh measured at a candidate that faces
///   down, when it is at least `smallestPartSquareMeters` and, if narrow (no 0.6 m square fits in it, a bulkhead or a
///   shelf), at least `narrowCeilingPartLowestMeters` above the floor; or of any size when the nearest wall's top
///   within `lowerCeilingWallReachMeters` agrees with its height. And the top of the nearest wall, when the candidate's
///   middle is within `lowerCeilingWallReachMeters` of that wall's foot (a diffuser in a soffit sits next to the wall
///   the soffit meets), unless the mesh measured a ceiling over the candidate's own cells higher than it, as over a
///   hanging light. Every height counts only `RoomLevelParts.lowestCeilingPartMeters` or more above the floor under it.
/// The parts are labeled and judged (wall, furniture) once, when the rules are made.
struct VentRoomHeights: Sendable {
    /// How near the foot of the nearest wall a candidate must be for that wall's top to count as a lowered ceiling: the
    /// depth of a soffit over kitchen cabinets or a bulkhead along a wall (0.3 to 0.6 m).
    static let lowerCeilingWallReachMeters: Float = 0.6
    /// Fix round 2 (review 2, N3): a narrow ceiling part (a bulkhead, a shelf) counts only this high above the floor or
    /// higher. Shelves stop near 2 m (what a person can reach); soffits over wall cabinets start near 2.1 m.
    static let narrowCeilingPartLowestMeters: Float = 2.1

    /// Today's single heights: the lowest floor corner and the highest wall top.
    let lowestFloorY: Float
    let highestCeilingY: Float
    private let floors: [RoomSurface]
    private let plan: VentWallPlan
    private let parts: RoomLevelPartsIndex?
    /// For each floor part (by id): whether it may be a floor (it reaches two walls and is no furniture top).
    private let floorPartIsAFloor: [Bool]

    init(lowestFloorY: Float, highestCeilingY: Float, floors: [RoomSurface], furniture: [RoomObject], plan: VentWallPlan, parts: RoomLevelParts?) {
        self.lowestFloorY = lowestFloorY
        self.highestCeilingY = highestCeilingY
        self.floors = floors.filter { $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        self.plan = plan
        let index = RoomLevelPartsIndex(parts)
        self.parts = index
        let near = (index?.gridMeters ?? 0) + HVACDetectionConstants.roomSurfaceDistanceMeters
        floorPartIsAFloor = index?.floor.parts.map { part in
            Self.wallsReached(by: part, plan: plan, within: near) >= 2 && !Self.isAFurnitureTop(part, furniture: furniture)
        } ?? []
    }

    private var reach: Float { HVACDetectionConstants.roomSurfaceDistanceMeters }

    /// Whether the mesh's floor or ceiling parts were given.
    var hasParts: Bool { parts != nil }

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
        let platforms = parts.parts(of: parts.floor, around: point, radius: radius, from: roomPlan, to: highest).filter { part in
            part.squareMeters >= RoomLevelPartsIndex.smallestPartSquareMeters && floorPartIsAFloor[part.id]
        }
        return platforms.map(\.height).max().map { max($0, roomPlan) } ?? roomPlan
    }

    /// How many walls a cell of the part lies within `distance` of (their feet, seen from above).
    private static func wallsReached(by part: RoomLevelPartsIndex.Part, plan: VentWallPlan, within distance: Float) -> Int {
        plan.segments.filter { segment in
            part.cellMiddles.contains { Self.distance(from: $0, to: segment) <= distance }
        }.count
    }

    private static func distance(from point: SIMD2<Float>, to segment: VentWallPlan.Segment) -> Float {
        let along = segment.b - segment.a
        let share = min(1, max(0, simd_dot(point - segment.a, along) / max(simd_length_squared(along), .ulpOfOne)))
        return simd_distance(point, segment.a + share * along)
    }

    /// A cell of the part lies over the box of a piece of furniture, at its top.
    private static func isAFurnitureTop(_ part: RoomLevelPartsIndex.Part, furniture: [RoomObject]) -> Bool {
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
        let wallTop = plan.nearestTop(to: SIMD2(point.x, point.z))
            .flatMap { $0.distance <= Self.lowerCeilingWallReachMeters && $0.top >= lowest ? $0.top : nil }
        if facesDown, let parts {
            for part in parts.parts(of: parts.ceiling, around: point, radius: radius, from: max(lowest, point.y - reach), to: point.y + reach) {
                let wallAgrees = wallTop.map { abs($0 - part.height) <= RoomLevelPartsIndex.sameHeightMeters } ?? false
                let isLargeEnough = part.squareMeters >= RoomLevelPartsIndex.smallestPartSquareMeters
                    && (!part.isNarrow || part.height >= floorY + Self.narrowCeilingPartLowestMeters)
                if wallAgrees || isLargeEnough { heights.append(part.height) }
            }
        }
        if let wallTop, !(parts?.measuredACeiling(around: point, radius: radius, above: point.y + reach) ?? false) {
            heights.append(wallTop)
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
