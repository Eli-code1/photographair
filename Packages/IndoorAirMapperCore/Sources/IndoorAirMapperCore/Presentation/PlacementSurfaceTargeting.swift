import Foundation
import simd

/// The surface a tap lands on while placing in the 3D review, chosen by the person (task 45).
public enum PlacementSurface: String, CaseIterable, Sendable, Identifiable {
    case ceiling, wall, floor, tableOrShelf

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ceiling: return "Ceiling"
        case .wall: return "Wall"
        case .floor: return "Floor"
        case .tableOrShelf: return "Table or shelf"
        }
    }
}

/// Which surfaces make sense for what is placed, and which one is chosen at the start.
public enum PlacementSurfaceChoice {
    public static func choices(for goal: RoomModelPlacementGoal) -> [PlacementSurface] {
        switch goal {
        case .hvac, .moveHVAC: return [.ceiling, .wall, .floor]
        // Guidance version 5: an AerosolSense stands on a surface, never on a stand or a wall.
        case .sampler, .moveSampler: return [.tableOrShelf, .floor]
        case .referencePoint: return []
        }
    }

    /// Nil means a tap lands on what it hits, as before task 45. From "Top" a new vent most
    /// likely goes on the ceiling, which a tap from above could not reach before.
    public static func initial(for goal: RoomModelPlacementGoal, viewMode: ReviewViewMode) -> PlacementSurface? {
        if case .hvac = goal, viewMode == .top { return .ceiling }
        return nil
    }

    /// The surface a ghost stands on, so a drag started without a choice stays on it.
    public static func surface(of target: RoomModelHitTarget) -> PlacementSurface? {
        switch target {
        case .ceiling: return .ceiling
        case .surface(let kind, _):
            switch kind {
            case .floor: return .floor
            case .wall, .door, .window, .opening: return .wall
            }
        case .object(_, _, let face): return face == .top ? .tableOrShelf : nil
        }
    }
}

/// Why a tap did not land.
public enum PlacementTargetMiss: Equatable, Sendable {
    case nothingHit, outsideTheWalls, noTopThere

    public var message: String {
        switch self {
        case .nothingHit: return RoomModelPlacementText.missMessage
        case .outsideTheWalls: return "That spot is outside the walls. Tap inside the room."
        case .noTopThere: return "No table or shelf top there. Tap on one, or choose Floor."
        }
    }
}

public enum PlacementTargetResult: Equatable, Sendable {
    case hit(RoomModelHit)
    case miss(PlacementTargetMiss)
}

/// Where a ray from the review camera lands on the chosen surface.
///
/// The ceiling is the plane at `RoomGeometry.ceilingY` (RoomPlan reports no ceiling surface) and is
/// hit from either side, so a tap from "Top" or from outside the room reaches it. The floor is hit
/// through furniture. A top is the upper face of what the review draws for an object under the ray
/// (the mattress of a bed, the seat of a sofa, task b85), also behind a side the ray meets first.
/// A wall is the wall the ray meets, or, in "Top" and when the ray meets none, the
/// wall nearest the point below the tap, at `wallHeight` or a start height under the ceiling.
public enum PlacementTargeting {
    /// Where a vent put on a wall from above starts: high on the wall, where return grilles sit.
    public static let wallStartBelowCeilingMeters: Float = 0.3
    /// A tap in "Top" on the drawn line of a wall lands a little outside it half the time.
    public static let wallPlanToleranceMeters: Float = 0.25
    private static let parallelTolerance: Float = 1e-6
    private static let edgeTolerance: Float = 1e-4
    private static let upCosine: Float = 0.7
    /// How far off a wall the inside of the room is probed, to turn a wall's normal into the room.
    private static let insideProbeMeters: Float = 0.05
    /// How far past the side of a box a tap is checked for a drawn part (more than a mattress's inset).
    private static let sideProbeMeters: Float = 0.03

    /// Task 55 (review B, minor 5): where a ghost on a wall is landed again from above when the
    /// person picks another surface. Its point lies on the wall line, where the outline may not
    /// count it as inside, so it is taken a little into the room along the hit's normal first.
    public static func relandPoint(of hit: RoomModelHit) -> SIMD3<Float> {
        guard SpatialMath.isFinite(hit.normal), simd_length(hit.normal) > 1e-6 else { return hit.position }
        return hit.position + simd_normalize(hit.normal) * insideProbeMeters
    }

    /// `tops`: the drawn furniture tops, built once with the geometry (the review keeps them), so a
    /// drag frame builds no furniture model. Left out, each object under the ray is prepared on the spot.
    public static func target(origin: SIMD3<Float>, direction: SIMD3<Float>, surface: PlacementSurface?, geometry: RoomGeometry, isPlanView: Bool, wallHeight: Float? = nil, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> PlacementTargetResult {
        guard SpatialMath.isFinite(origin), SpatialMath.isFinite(direction), simd_length(direction) > 1e-9 else { return .miss(.nothingHit) }
        let unit = simd_normalize(direction)
        let outline = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        switch surface {
        case nil: return asTapped(origin: origin, direction: unit, geometry: geometry, outline: outline, tops: tops)
        case .ceiling: return ceiling(origin: origin, direction: unit, geometry: geometry, outline: outline)
        case .floor: return floor(origin: origin, direction: unit, geometry: geometry, outline: outline)
        case .tableOrShelf: return top(origin: origin, direction: unit, geometry: geometry, outline: outline, tops: tops)
        case .wall: return wall(origin: origin, direction: unit, geometry: geometry, outline: outline, isPlanView: isPlanView, wallHeight: wallHeight)
        }
    }

    // MARK: As tapped

    /// The nearest thing, as before task 45, but never a spot behind the walls (the rule of the
    /// suggested spots, e42f434). A wall, door, or window lies on the outline itself and is kept.
    /// Audit H13: Review in 3D opens with the camera outside the room and draws the walls see through, so a ray that
    /// meets a wall, door or window from outside goes on to what lies inside (the far wall, the floor), as the person
    /// sees it. When nothing inside is met, the outer wall is kept. A wall, door or window always faces into the room,
    /// as the Wall choice does.
    private static func asTapped(origin: SIMD3<Float>, direction: SIMD3<Float>, geometry: RoomGeometry, outline: AirflowWallOutline, tops: DrawnFurnitureTops) -> PlacementTargetResult {
        guard var hit = RoomModelRaycaster.raycast(origin: origin, direction: direction, in: geometry) else { return .miss(.nothingHit) }
        if case .surface(let kind, let id) = hit.target, kind != .floor {
            let surface = geometry.surfaces.first { $0.id == id }
            let inward = surface.flatMap { intoTheRoom($0.worldNormal, at: hit.position, outline: outline) }
            if let inward, simd_dot(inward, direction) > 0 {
                // Seen from outside: the first thing beyond it, if it is in the room.
                let beyond = hit.position + direction * insideProbeMeters
                if case .hit(let inside) = asTapped(origin: beyond, direction: direction, geometry: geometry, outline: outline, tops: tops) {
                    var further = inside
                    further.distance += simd_distance(origin, beyond)
                    return .hit(further)
                }
            }
            if let inward { hit.normal = inward }
            return .hit(hit)
        }
        hit = onDrawnTop(hit, origin: origin, direction: direction, geometry: geometry, tops: tops)
        return outline.contains(hit.position) ? .hit(hit) : .miss(.outsideTheWalls)
    }

    // MARK: Ceiling and floor

    private static func ceiling(origin: SIMD3<Float>, direction: SIMD3<Float>, geometry: RoomGeometry, outline: AirflowWallOutline) -> PlacementTargetResult {
        guard let ceilingY = geometry.ceilingY, let distance = planeDistance(origin: origin, direction: direction, y: ceilingY) else { return .miss(.nothingHit) }
        let point = origin + direction * distance
        let position = SIMD3<Float>(point.x, ceilingY, point.z)
        guard outline.contains(position) else { return .miss(.outsideTheWalls) }
        return .hit(RoomModelHit(position: position, normal: SIMD3(0, -1, 0), target: .ceiling, distance: distance))
    }

    private static func floor(origin: SIMD3<Float>, direction: SIMD3<Float>, geometry: RoomGeometry, outline: AirflowWallOutline) -> PlacementTargetResult {
        let floors = geometry.surfaces.filter { $0.kind == .floor }
        let floorOnly = RoomGeometry(source: geometry.source, surfaces: floors, objects: [], capturedAt: geometry.capturedAt)
        var found = RoomModelRaycaster.raycast(origin: origin, direction: direction, in: floorOnly)
        // A scan whose floor stops short of the walls: the plane at the floor height.
        if found == nil, let floorY = geometry.floorY, let floorID = floors.first?.id,
           let distance = planeDistance(origin: origin, direction: direction, y: floorY) {
            let point = origin + direction * distance
            found = RoomModelHit(position: SIMD3(point.x, floorY, point.z), normal: SIMD3(0, 1, 0), target: .surface(kind: .floor, id: floorID), distance: distance)
        }
        guard var hit = found else { return .miss(.nothingHit) }
        guard outline.contains(hit.position) else { return .miss(.outsideTheWalls) }
        // From below the floor the raycaster turns the normal to the camera; a floor faces up.
        hit.normal = SIMD3(0, 1, 0)
        return .hit(hit)
    }

    private static func planeDistance(origin: SIMD3<Float>, direction: SIMD3<Float>, y: Float) -> Float? {
        guard abs(direction.y) > parallelTolerance else { return nil }
        let distance = (y - origin.y) / direction.y
        return distance.isFinite && distance > 0 ? distance : nil
    }

    // MARK: Tops

    private static func top(origin: SIMD3<Float>, direction: SIMD3<Float>, geometry: RoomGeometry, outline: AirflowWallOutline, tops: DrawnFurnitureTops) -> PlacementTargetResult {
        var best: RoomModelHit?
        for object in geometry.objects {
            guard let candidate = drawnTopHit(object, origin: origin, direction: direction, tops: tops) else { continue }
            if let current = best, current.distance <= candidate.distance { continue }
            best = candidate
        }
        guard let best else { return .miss(.noTopThere) }
        return outline.contains(best.position) ? .hit(best) : .miss(.outsideTheWalls)
    }

    /// Task b85: a tap on an object's box lands on the drawn top the ray comes down onto (a bed's box
    /// reaches the top of its headboard, its mattress is much lower). A side of the box over a lower
    /// drawn top (above a mattress, seen from the foot of the bed) lands on that top too; a side where
    /// a part is drawn (the back of a sofa seen from behind), a side with no drawn top behind it, and
    /// a bottom stay as hit.
    private static func onDrawnTop(_ hit: RoomModelHit, origin: SIMD3<Float>, direction: SIMD3<Float>, geometry: RoomGeometry, tops: DrawnFurnitureTops) -> RoomModelHit {
        guard case .object(_, let id, let face) = hit.target, face != .bottom,
              let object = geometry.objects.first(where: { $0.id == id }) else { return hit }
        if face == .side, tops.isDrawn(at: hit.position + direction * sideProbeMeters, of: object) { return hit }
        if let drawn = tops.firstTop(of: object, origin: origin, direction: direction) { return drawn }
        guard face == .top, var under = tops.topUnder(hit.position, of: object) else { return hit }
        under.distance = simd_distance(origin, under.position)
        return under
    }

    /// Task b85: the drawn top the ray comes down onto; where the drawing has none under the ray (a
    /// gap), the drawn top straight under the point where the ray meets the top of the box; then
    /// that point itself, as before.
    private static func drawnTopHit(_ object: RoomObject, origin: SIMD3<Float>, direction: SIMD3<Float>, tops: DrawnFurnitureTops) -> RoomModelHit? {
        if let drawn = tops.firstTop(of: object, origin: origin, direction: direction) { return drawn }
        guard let box = topHit(object, origin: origin, direction: direction) else { return nil }
        guard var under = tops.topUnder(box.position, of: object) else { return box }
        under.distance = simd_distance(origin, under.position)
        return under
    }

    /// The upper face of an upright box: the plane of its local +Y face, inside its footprint.
    private static func topHit(_ object: RoomObject, origin: SIMD3<Float>, direction: SIMD3<Float>) -> RoomModelHit? {
        let matrix = object.transform.simdMatrix
        let half = simd_abs(object.dimensions.simd) / 2
        guard SpatialMath.isFinite(half), half.min() > 0, abs(matrix.determinant) > 1e-9 else { return nil }
        let up = simd_normalize(SIMD3<Float>(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z))
        guard up.y >= upCosine else { return nil }
        let inverse = matrix.inverse
        let o = inverse * SIMD4<Float>(origin, 1)
        let d = inverse * SIMD4<Float>(direction, 0)
        guard abs(d.y) > parallelTolerance else { return nil }
        let distance = (half.y - o.y) / d.y
        guard distance.isFinite, distance > 0 else { return nil }
        let local = SIMD3<Float>(o.x, o.y, o.z) + SIMD3<Float>(d.x, d.y, d.z) * distance
        guard abs(local.x) <= half.x + edgeTolerance, abs(local.z) <= half.z + edgeTolerance else { return nil }
        return RoomModelHit(position: origin + direction * distance, normal: up, target: .object(category: object.category, id: object.id, face: .top), distance: distance)
    }

    // MARK: Walls

    private static func wall(origin: SIMD3<Float>, direction: SIMD3<Float>, geometry: RoomGeometry, outline: AirflowWallOutline, isPlanView: Bool, wallHeight: Float?) -> PlacementTargetResult {
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        guard !walls.isEmpty else { return .miss(.nothingHit) }
        if !isPlanView {
            let wallsOnly = RoomGeometry(source: geometry.source, surfaces: walls, objects: [], capturedAt: geometry.capturedAt)
            if var hit = RoomModelRaycaster.raycast(origin: origin, direction: direction, in: wallsOnly),
               case .surface(_, let id) = hit.target, let wall = walls.first(where: { $0.id == id }) {
                hit.normal = intoTheRoom(wall.worldNormal, at: hit.position, outline: outline) ?? hit.normal
                return .hit(hit)
            }
        }
        // The point on the floor under the tap, and the wall nearest it seen from above.
        guard let floorY = geometry.floorY, let ceilingY = geometry.ceilingY,
              let distance = planeDistance(origin: origin, direction: direction, y: floorY) else { return .miss(.nothingHit) }
        let tapped = origin + direction * distance
        var nearest: (wall: RoomSurface, point: SIMD2<Float>, distance: Float)?
        for wall in walls {
            guard let foot = wall.planFoot else { continue }
            let point = closestPoint(SIMD2(tapped.x, tapped.z), onSegment: foot)
            let gap = simd_distance(point, SIMD2(tapped.x, tapped.z))
            if let current = nearest, current.distance <= gap { continue }
            nearest = (wall, point, gap)
        }
        guard let nearest else { return .miss(.nothingHit) }
        guard outline.contains(tapped) || nearest.distance <= wallPlanToleranceMeters else { return .miss(.outsideTheWalls) }
        let wallTop = nearest.wall.worldCorners.map(\.y).max() ?? ceilingY
        let wallBottom = nearest.wall.worldCorners.map(\.y).min() ?? floorY
        let wanted = wallHeight ?? (ceilingY - wallStartBelowCeilingMeters)
        let height = min(max(wanted, wallBottom), wallTop)
        let position = SIMD3<Float>(nearest.point.x, height, nearest.point.y)
        let normal = intoTheRoom(nearest.wall.worldNormal, at: position, outline: outline) ?? nearest.wall.worldNormal
        return .hit(RoomModelHit(position: position, normal: normal, target: .surface(kind: .wall, id: nearest.wall.id), distance: simd_distance(origin, position)))
    }

    /// The wall's normal turned to the side the room is on. Nil when neither side reads as inside
    /// (too few walls to tell), so the caller keeps what it has.
    private static func intoTheRoom(_ normal: SIMD3<Float>, at point: SIMD3<Float>, outline: AirflowWallOutline) -> SIMD3<Float>? {
        guard simd_length(normal) > 0 else { return nil }
        let front = outline.contains(point + normal * insideProbeMeters)
        let back = outline.contains(point - normal * insideProbeMeters)
        if front, !back { return normal }
        if back, !front { return -normal }
        return nil
    }

    private static func closestPoint(_ point: SIMD2<Float>, onSegment segment: (SIMD2<Float>, SIMD2<Float>)) -> SIMD2<Float> {
        let along = segment.1 - segment.0
        let length = simd_length_squared(along)
        guard length > 1e-9 else { return segment.0 }
        let share = min(1, max(0, simd_dot(point - segment.0, along) / length))
        return segment.0 + along * share
    }
}
