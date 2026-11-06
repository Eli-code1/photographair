import Foundation
import simd

public enum VentIntoRoomConstants {
    /// A vent farther than this outside the room model (beyond the walls seen from above, above the ceiling, or
    /// below the floor) is moved in. Closer than this it is on its surface: rounding, not a wrong place.
    public static let outsideToleranceMeters: Float = 0.01
    /// A vent moved in sits this far in front of its surface, as the estimate's own snap puts it.
    public static let standoffMeters: Float = AirflowConstants.snappedVentStandoffMeters
    /// A move longer than this is recorded as far, so it stands out in the record.
    public static let farMoveMeters: Float = 0.5
    /// The room model "had that surface nearby" when the vent's saved place was this close to it.
    public static let nearbySurfaceMeters: Float = 0.5
    /// A vent whose own facing leans less than this from its surface's keeps it (a register's louvers can lean
    /// 30 degrees, and the direction control uses that lean). More, and it is turned to face the room.
    public static let keptLeanDegrees: Float = VentSurfaceSnapConstants.maximumAngleDegrees
}

/// Which way a vent was outside the room model. One vent can be outside more than one way.
public enum VentOutsideSide: String, Codable, Sendable, CaseIterable {
    case outsideWalls, aboveCeiling, belowFloor
}

extension VentMountSurface: Codable {}

/// One vent moved into the room: the vent as it is saved now, and the facts of the move for the record.
public struct VentIntoRoomMove: Equatable, Sendable {
    /// The vent with its new place (and, when it faced away, its new facing).
    public var vent: HVACAnnotation
    public var from: SIMD3<Float>
    public var to: SIMD3<Float>
    /// The surface it was put on: its own mounting surface, judged by the way it faces.
    public var surface: VentMountSurface
    /// Empty only for the estimate's own fallback, which moves a vent that faces into a nearby surface.
    public var outside: [VentOutsideSide]
    /// From where it was saved to the nearest part of that surface in the room model.
    public var surfaceDistanceMeters: Float
    /// True when it faced away from the room and was turned to face into it.
    public var turned: Bool

    public var distanceMeters: Float { simd_distance(from, to) }
    public var isFar: Bool { distanceMeters > VentIntoRoomConstants.farMoveMeters }
    public var isSurfaceNearby: Bool { surfaceDistanceMeters <= VentIntoRoomConstants.nearbySurfaceMeters }
}

/// Task b85 (the owner: "If the return is outside the room model in the airflow, just move it in"): a vent of
/// any type whose saved place is outside the room model goes onto the nearest point of the surface it belongs
/// on, just in front of it, facing into the room. Any distance: a far move is still made, and recorded as far.
/// A room with no scan has no room model, and its vents stay as they are.
public enum VentIntoRoom {
    /// Nil when the vent is inside the room model, or there is none to judge by.
    public static func move(_ vent: HVACAnnotation, geometry: RoomGeometry?) -> VentIntoRoomMove? {
        guard let model = VentRoomModel(geometry: geometry) else { return nil }
        return move(vent, model: model)
    }

    /// Every vent of `hvac` that moves, in their order.
    public static func moves(_ hvac: [HVACAnnotation], geometry: RoomGeometry?) -> [VentIntoRoomMove] {
        guard let model = VentRoomModel(geometry: geometry) else { return [] }
        return hvac.compactMap { move($0, model: model) }
    }

    static func move(_ vent: HVACAnnotation, model: VentRoomModel) -> VentIntoRoomMove? {
        let from = vent.transform.position
        guard SpatialMath.isFinite(from) else { return nil }
        let outside = model.outsideSides(of: from)
        guard !outside.isEmpty else { return nil }
        let surface = VentDirectionFrame(vent: vent).surface
        guard let place = model.place(from, on: surface, outside: outside), SpatialMath.isFinite(place.point) else { return nil }
        let to = model.outsideSides(of: place.point).isEmpty ? place.point : model.pulledInside(place.point)
        guard SpatialMath.isFinite(to), model.outsideSides(of: to).isEmpty else { return nil }
        guard let placed = facingRoom(vent, at: to, inward: place.inward) else { return nil }
        return VentIntoRoomMove(vent: placed.vent, from: from, to: to, surface: surface, outside: outside, surfaceDistanceMeters: place.surfaceDistance, turned: placed.turned)
    }

    /// The vent at `position`. Its own facing stays when it leans less than `keptLeanDegrees` from `inward`;
    /// otherwise the plate, its measured facing and a chosen direction turn together by the smallest turn.
    private static func facingRoom(_ vent: HVACAnnotation, at position: SIMD3<Float>, inward: SIMD3<Float>) -> (vent: HVACAnnotation, turned: Bool)? {
        var moved = vent
        let measured = VentDirectionFrame.unit(vent.surfaceNormal?.simd)
        // No measured facing reads as a ceiling vent facing down (`VentDirectionFrame`), which is what it is here.
        let facing = measured ?? SIMD3<Float>(0, -1, 0)
        if simd_dot(facing, inward) >= cos(VentIntoRoomConstants.keptLeanDegrees * .pi / 180) {
            guard let transform = try? vent.transform.settingPosition(position) else { return nil }
            moved.transform = transform
            return (moved, false)
        }
        let turn = Self.turn(from: facing, to: inward)
        var matrix = simd_float4x4(turn) * vent.transform.simdMatrix
        matrix.columns.3 = SIMD4<Float>(position, 1)
        guard let transform = try? SpatialTransform(validating: matrix) else { return nil }
        moved.transform = transform
        moved.surfaceNormal = CodableVector3(inward)
        moved.direction = vent.direction.map { CodableVector3(turn.act($0.simd)) }
        return (moved, true)
    }

    /// The smallest turn from `a` to `b`. Facing exactly the other way, a wall vent turns about the vertical and
    /// a ceiling or floor vent about a level axis, so neither ends up upside down.
    static func turn(from a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_quatf {
        if simd_dot(a, b) > -0.999 { return simd_quatf(from: a, to: b) }
        let up = SIMD3<Float>(0, 1, 0)
        let axis = abs(a.y) < 0.7 ? up : simd_normalize(simd_cross(a, SIMD3<Float>(1, 0, 0)))
        return simd_quatf(angle: .pi, axis: axis)
    }
}

/// The room model as far as vents are concerned: its walls, its floor, and the ceiling at the top of the walls
/// (RoomPlan reports no ceiling).
struct VentRoomModel {
    let floorY: Float?
    let ceilingY: Float?
    let walls: [RoomSurface]
    let floors: [RoomSurface]
    let outline: AirflowWallOutline
    /// The middle of the floor seen from above (x, z).
    let middle: SIMD2<Float>

    init?(geometry: RoomGeometry?) {
        guard let geometry, let low = geometry.boundsMin, let high = geometry.boundsMax,
              SpatialMath.isFinite(low), SpatialMath.isFinite(high) else { return nil }
        walls = geometry.surfaces.filter { $0.kind == .wall && $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        floors = geometry.surfaces.filter { $0.kind == .floor && $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        guard !walls.isEmpty || !floors.isEmpty else { return nil }
        floorY = geometry.floorY
        ceilingY = geometry.ceilingY
        outline = AirflowWallOutline(walls: walls)
        let box = AirflowBox(minimum: low, maximum: high)
        middle = outline.floorMiddle(in: box) ?? SIMD2((low.x + high.x) / 2, (low.z + high.z) / 2)
    }

    private var tolerance: Float { VentIntoRoomConstants.outsideToleranceMeters }
    private var standoff: Float { VentIntoRoomConstants.standoffMeters }

    func outsideSides(of point: SIMD3<Float>) -> [VentOutsideSide] {
        var sides: [VentOutsideSide] = []
        if outsideWallsDistance(point) > tolerance { sides.append(.outsideWalls) }
        if let ceilingY, point.y > ceilingY + tolerance { sides.append(.aboveCeiling) }
        if let floorY, point.y < floorY - tolerance { sides.append(.belowFloor) }
        return sides
    }

    /// How far outside the walls `point` is seen from above, 0 inside or when the walls can't tell.
    func outsideWallsDistance(_ point: SIMD3<Float>) -> Float {
        guard outline.canTellInside, !outline.contains(point) else { return 0 }
        return outline.distance(from: point)
    }

    /// Where a vent mounted on `surface` goes: the point just in front of the nearest point of that surface,
    /// the direction into the room there, and how far the saved place was from the surface. Nil when the room
    /// model has no such surface.
    func place(_ point: SIMD3<Float>, on surface: VentMountSurface, outside: [VentOutsideSide]) -> (point: SIMD3<Float>, inward: SIMD3<Float>, surfaceDistance: Float)? {
        switch surface {
        case .ceiling:
            guard let ceilingY else { return nil }
            let flat = outside.contains(.outsideWalls) ? flatInside(point) : SIMD2(point.x, point.z)
            let distance = simd_length(SIMD2(outsideWallsDistance(point), point.y - ceilingY))
            return (SIMD3(flat.x, ceilingY - standoff, flat.y), SIMD3(0, -1, 0), distance)
        case .floor:
            guard let floorY else { return nil }
            let flat = outside.contains(.outsideWalls) ? flatInside(point) : SIMD2(point.x, point.z)
            let distance = floors.isEmpty
                ? simd_length(SIMD2(outsideWallsDistance(point), point.y - floorY))
                : floors.map { simd_distance(point, Self.nearestPoint(on: $0, to: point, margin: 0)) }.min() ?? .infinity
            return (SIMD3(flat.x, floorY + standoff, flat.y), SIMD3(0, 1, 0), distance)
        case .wall:
            let nearest = walls.map { wall in (wall: wall, point: Self.nearestPoint(on: wall, to: point, margin: standoff)) }
                .min { simd_distance(point, $0.point) < simd_distance(point, $1.point) }
            guard let nearest else { return nil }
            let inward = inwardNormal(of: nearest.wall, at: nearest.point)
            var target = nearest.point + inward * standoff
            if let floorY { target.y = max(target.y, floorY + standoff) }
            if let ceilingY { target.y = min(target.y, ceilingY - standoff) }
            let distance = simd_distance(point, Self.nearestPoint(on: nearest.wall, to: point, margin: 0))
            return (target, inward, distance)
        }
    }

    /// `point` taken level into the walls, kept at its height. Used when the surface's own point is still
    /// outside (a corner where the walls of the scan do not quite meet).
    func pulledInside(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let flat = flatInside(point)
        return SIMD3(flat.x, point.y, flat.y)
    }

    /// The nearest place inside the walls, seen from above: just in from the nearest wall's foot, or, where that
    /// is not inside (a corner), the first place inside on the way to the middle of the floor.
    private func flatInside(_ point: SIMD3<Float>) -> SIMD2<Float> {
        let flat = SIMD2(point.x, point.z)
        guard outline.canTellInside, !outline.contains(point), let foot = outline.nearestFoot(from: point) else { return flat }
        let isInside = { (candidate: SIMD2<Float>) in outline.contains(SIMD3(candidate.x, point.y, candidate.y)) }
        if let away = foot.towardPoint {
            let onFoot = flat - away * foot.distance
            for inset in [standoff, 2 * standoff, 0.02, 0.05, 0.1, 0.25] {
                let candidate = onFoot - away * inset
                if isInside(candidate) { return candidate }
            }
        }
        let toMiddle = middle - flat
        let length = simd_length(toMiddle)
        guard length > AirflowConstants.degenerateLength else { return middle }
        let step: Float = 0.02
        var travelled = step
        while travelled < length {
            let candidate = flat + toMiddle / length * travelled
            if isInside(candidate) { return candidate + toMiddle / length * standoff }
            travelled += step
        }
        return middle
    }

    /// The wall's normal on the room's side: the side that is inside the walls, or else the one toward the
    /// middle of the floor.
    private func inwardNormal(of wall: RoomSurface, at point: SIMD3<Float>) -> SIMD3<Float> {
        var normal = wall.worldNormal
        normal.y = 0
        guard let unit = VentDirectionFrame.unit(normal) else {
            return VentDirectionFrame.unit(SIMD3(middle.x - point.x, 0, middle.y - point.z)) ?? SIMD3(0, 0, 1)
        }
        if outline.canTellInside {
            let front = outline.contains(point + unit * 0.1)
            let back = outline.contains(point - unit * 0.1)
            if front != back { return front ? unit : -unit }
        }
        return simd_dot(unit, SIMD3(middle.x - point.x, 0, middle.y - point.z)) >= 0 ? unit : -unit
    }

    /// The nearest point of a surface rectangle to `point`, kept `margin` in from its edges where it is wide enough.
    static func nearestPoint(on surface: RoomSurface, to point: SIMD3<Float>, margin: Float) -> SIMD3<Float> {
        let matrix = surface.transform.simdMatrix
        let local = matrix.inverse * SIMD4<Float>(point, 1)
        let halfWidth = surface.dimensions.x / 2
        let halfHeight = surface.dimensions.y / 2
        let x = Self.clamp(local.x, half: halfWidth, margin: margin)
        let y = Self.clamp(local.y, half: halfHeight, margin: margin)
        let world = matrix * SIMD4<Float>(x, y, 0, 1)
        return SIMD3(world.x, world.y, world.z)
    }

    private static func clamp(_ value: Float, half: Float, margin: Float) -> Float {
        let limit = max(half - margin, 0)
        return min(max(value, -limit), limit)
    }
}
