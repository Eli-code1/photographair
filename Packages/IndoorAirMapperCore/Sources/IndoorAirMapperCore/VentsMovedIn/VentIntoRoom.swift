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
    /// Fix round 1: wall feet whose ends are this close count as meeting. A wider gap (a wall the scan missed,
    /// an opening with no wall around it) leaves the outline open, and nothing is moved sideways.
    public static let wallEndGapMeters: Float = 0.15
    /// Fix round 1: two surfaces this close in distance are a tie, and the vent's own facing decides.
    public static let surfaceTieMeters: Float = 0.10
    /// Fix round 1: the ceiling over a spot is the highest top of the walls around it: the nearest wall and
    /// every wall at most this much farther away.
    public static let ceilingWallsWithinMeters: Float = 1.0
    /// A vent whose own facing leans less than this from its surface's keeps it (a register's louvers can lean
    /// 30 degrees, and the direction control uses that lean). More, and it is turned to face the room.
    public static let keptLeanDegrees: Float = VentSurfaceSnapConstants.maximumAngleDegrees
}

/// Which way a vent was outside the room model. One vent can be outside more than one way.
public enum VentOutsideSide: String, Codable, Sendable, CaseIterable {
    case outsideWalls, aboveCeiling, belowFloor
}

extension VentMountSurface: Codable {}

/// What happened to a vent found outside the room model.
public enum VentMoveOutcome: String, Codable, Sendable, CaseIterable {
    /// Moved into the room.
    case moved
    /// Fix round 1: left where it was saved, since the walls of the scan don't close (a gap, a missing wall,
    /// a partition), so inside and outside can't be told for sure. The estimate's own snap still applies.
    case notMovedOutlineOpen
    /// Left where it was saved, since the room model has no surface to put it on (no walls, or no place inside).
    case notMovedNoSurface
}

/// One vent found outside the room model: the vent as it is saved now, and the facts for the record.
public struct VentIntoRoomMove: Equatable, Sendable {
    /// The vent with its new place (and, when it faced away, its new facing). Unchanged when not moved.
    public var vent: HVACAnnotation
    public var from: SIMD3<Float>
    /// Where it is now: `from` when not moved.
    public var to: SIMD3<Float>
    /// The surface it was put on (or would have been): the nearest of ceiling, wall and floor to where it was,
    /// its own facing deciding a tie.
    public var surface: VentMountSurface
    /// Empty only for the estimate's own fallback, which moves a vent that faces into a nearby surface.
    public var outside: [VentOutsideSide]
    /// From where it was saved to the nearest part of that surface in the room model.
    public var surfaceDistanceMeters: Float
    /// True when it faced away from the room and was turned to face into it.
    public var turned: Bool
    public var outcome: VentMoveOutcome = .moved

    public var isMoved: Bool { outcome == .moved }
    public var distanceMeters: Float { simd_distance(from, to) }
    public var isFar: Bool { distanceMeters > VentIntoRoomConstants.farMoveMeters }
    public var isSurfaceNearby: Bool { surfaceDistanceMeters <= VentIntoRoomConstants.nearbySurfaceMeters }
}

/// Task b85 (the owner: "If the return is outside the room model in the airflow, just move it in"): a vent of
/// any type whose saved place is outside the room model goes onto the nearest point of the surface it belongs
/// on, just in front of it, facing into the room. Any distance: a far move is still made, and recorded as far.
/// A room with no scan has no room model, and its vents stay as they are.
///
/// Fix round 1 (the controller: a vent that's really inside the room must never be moved): sideways, a vent
/// counts as outside only when the walls of the scan close into one outline and the vent is clearly outside it.
/// With an open outline it stays where it was saved, and that is recorded. The surface is the nearest of
/// ceiling, wall and floor to where the vent is; its facing only breaks a tie. The ceiling over a spot is the
/// top of the walls around it.
public enum VentIntoRoom {
    /// Nil when the vent is inside the room model, or there is none to judge by. A vent outside that can't be
    /// moved comes back with an outcome that says why, and the vent unchanged.
    public static func move(_ vent: HVACAnnotation, geometry: RoomGeometry?) -> VentIntoRoomMove? {
        guard let model = VentRoomModel(geometry: geometry) else { return nil }
        return move(vent, model: model)
    }

    /// Every vent of `hvac` found outside, moved or not, in their order.
    public static func moves(_ hvac: [HVACAnnotation], geometry: RoomGeometry?) -> [VentIntoRoomMove] {
        guard let model = VentRoomModel(geometry: geometry) else { return [] }
        return hvac.compactMap { move($0, model: model) }
    }

    static func move(_ vent: HVACAnnotation, model: VentRoomModel) -> VentIntoRoomMove? {
        let from = vent.transform.position
        guard SpatialMath.isFinite(from) else { return nil }
        var judged = model.judge(from)
        // Audit VENT-6: RoomPlan has no ceiling, and the walls' tops only bound it from below. A vent the camera
        // measured more than `roomSurfaceDistanceMeters` above them hangs under a higher ceiling (a vault, a tray, an
        // attic), so it is not moved down. One a few centimeters over them is on the room's own ceiling, as before.
        let measuredByCamera = vent.provenance.placementMethod == .visionProjection || vent.provenance.placementMethod == .lidarRaycast
        if measuredByCamera, judged.sides.contains(.aboveCeiling), let ceiling = model.ceilingY(at: from),
           from.y - ceiling > HVACDetectionConstants.roomSurfaceDistanceMeters {
            judged.sides.removeAll { $0 == .aboveCeiling }
        }
        let facing = VentDirectionFrame(vent: vent).surface
        func notMoved(_ outcome: VentMoveOutcome, surface: VentMountSurface) -> VentIntoRoomMove {
            VentIntoRoomMove(vent: vent, from: from, to: from, surface: surface, outside: judged.sides, surfaceDistanceMeters: 0, turned: false, outcome: outcome)
        }
        if judged.outlineOpen { return notMoved(.notMovedOutlineOpen, surface: facing) }
        guard !judged.sides.isEmpty else { return nil }
        guard let surface = model.surface(for: from, facing: facing, outside: judged.sides),
              let place = model.place(from, on: surface, outside: judged.sides), SpatialMath.isFinite(place.point)
        else { return notMoved(.notMovedNoSurface, surface: facing) }
        let to = model.judge(place.point).sides.isEmpty ? place.point : model.pulledInside(place.point)
        guard SpatialMath.isFinite(to), model.judge(to).sides.isEmpty, let placed = facingRoom(vent, at: to, inward: place.inward)
        else { return notMoved(.notMovedNoSurface, surface: surface) }
        return VentIntoRoomMove(vent: placed.vent, from: from, to: to, surface: surface, outside: judged.sides, surfaceDistanceMeters: place.surfaceDistance, turned: placed.turned)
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
        // Task b111: turned to face the room, so the lean the scan measured no longer applies.
        moved.plateTiltDegrees = nil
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

/// The walls of the scan seen from above, as the vents need them (fix round 1): their feet, their tops, and
/// whether they close into one outline.
struct VentWallPlan {
    struct Segment {
        var a: SIMD2<Float>
        var b: SIMD2<Float>
        var top: Float
    }

    let segments: [Segment]
    /// True when there are at least three walls and every end of a wall's foot meets the end of exactly one
    /// other within `wallEndGapMeters`: one loop, no gap, no partition standing on a wall (a T), no fork.
    let isClosed: Bool

    private static let rayCount = 8
    /// Turned off the room's own axes, so a ray is unlikely to run exactly through a corner.
    private static let rayAngleOffset: Float = 0.137

    init(walls: [RoomSurface]) {
        segments = walls.compactMap { wall in
            let corners = wall.worldCorners.filter(SpatialMath.isFinite)
            guard corners.count == 4 else { return nil }
            let foot = corners.sorted { $0.y < $1.y }.prefix(2).map { SIMD2($0.x, $0.z) }
            guard simd_distance(foot[0], foot[1]) > AirflowConstants.degenerateLength else { return nil }
            return Segment(a: foot[0], b: foot[1], top: corners.map(\.y).max() ?? 0)
        }
        let gap = VentIntoRoomConstants.wallEndGapMeters
        let ends = segments.enumerated().flatMap { index, segment in [(index, segment.a), (index, segment.b)] }
        let neighbors = ends.map { index, point in
            Set(ends.filter { $0.0 != index && simd_distance($0.1, point) <= gap }.map(\.0))
        }
        isClosed = segments.count >= 3 && neighbors.allSatisfy { $0.count == 1 }
            && Self.formOneLoop(segmentCount: segments.count, neighbors: neighbors)
    }

    /// Every wall reached by walking from the first one end to end. Two loops (a closet scanned as its own
    /// walls inside the room) each close but aren't one outline, and parity would call the closet outside.
    private static func formOneLoop(segmentCount: Int, neighbors: [Set<Int>]) -> Bool {
        var reached: Set<Int> = [0]
        var waiting = [0]
        while let index = waiting.popLast() {
            for next in neighbors[2 * index].union(neighbors[2 * index + 1]) where reached.insert(next).inserted {
                waiting.append(next)
            }
        }
        return reached.count == segmentCount
    }

    /// How many of the rays from `point` cross the walls an even number of times, which says outside.
    func outsideVotes(_ point: SIMD2<Float>) -> Int {
        (0..<Self.rayCount).filter { index in
            let angle = Self.rayAngleOffset + 2 * Float.pi * Float(index) / Float(Self.rayCount)
            let direction = SIMD2(cos(angle), sin(angle))
            return segments.filter { Self.ray(from: point, along: direction, crosses: $0) }.count.isMultiple(of: 2)
        }.count
    }

    /// Clearly outside: at least six of the eight rays say so (for a closed outline all of them do, away from
    /// its corners).
    func isClearlyOutside(_ point: SIMD2<Float>) -> Bool {
        outsideVotes(point) >= Self.rayCount - 2
    }

    func isInside(_ point: SIMD2<Float>) -> Bool {
        outsideVotes(point) * 2 < Self.rayCount
    }

    /// The nearest point of each wall's foot, and how far it is.
    private func feet(from point: SIMD2<Float>) -> [(segment: Segment, foot: SIMD2<Float>, distance: Float)] {
        segments.map { segment in
            let along = segment.b - segment.a
            let share = min(1, max(0, simd_dot(point - segment.a, along) / simd_length_squared(along)))
            let foot = segment.a + share * along
            return (segment, foot, simd_distance(point, foot))
        }
    }

    func distance(_ point: SIMD2<Float>) -> Float {
        feet(from: point).map(\.distance).min() ?? .infinity
    }

    func nearestFoot(_ point: SIMD2<Float>) -> SIMD2<Float>? {
        feet(from: point).min { $0.distance < $1.distance }?.foot
    }

    /// The ceiling over a spot: the highest top of the nearest wall and of every wall at most
    /// `ceilingWallsWithinMeters` farther. In a room of one height that is its height; where two heights meet it
    /// is the higher one, so a vent under the taller part is never taken for one above the ceiling.
    func ceiling(at point: SIMD2<Float>) -> Float? {
        let all = feet(from: point)
        guard let nearest = all.map(\.distance).min() else { return nil }
        return all.filter { $0.distance <= nearest + VentIntoRoomConstants.ceilingWallsWithinMeters }.map(\.segment.top).max()
    }

    /// Task 142: the tops of the same walls as `ceiling(at:)`, every one of them. Where a lowered part of the ceiling
    /// meets a wall, that wall's top is the lowered part's height.
    func tops(near point: SIMD2<Float>) -> [Float] {
        let all = feet(from: point)
        guard let nearest = all.map(\.distance).min() else { return [] }
        return all.filter { $0.distance <= nearest + VentIntoRoomConstants.ceilingWallsWithinMeters }.map(\.segment.top)
    }

    private static func ray(from origin: SIMD2<Float>, along direction: SIMD2<Float>, crosses segment: Segment) -> Bool {
        let edge = segment.b - segment.a
        let denominator = direction.x * edge.y - direction.y * edge.x
        guard abs(denominator) > AirflowConstants.degenerateLength else { return false }
        let offset = segment.a - origin
        let alongRay = (offset.x * edge.y - offset.y * edge.x) / denominator
        let alongSegment = (offset.x * direction.y - offset.y * direction.x) / denominator
        return alongRay > 0 && alongSegment >= 0 && alongSegment < 1
    }
}

/// The room model as far as vents are concerned: its walls, its floor, and the ceiling at the top of the walls
/// (RoomPlan reports no ceiling).
struct VentRoomModel {
    let floorY: Float?
    /// The highest wall top, for a spot with no wall to judge by.
    let highestCeilingY: Float?
    let walls: [RoomSurface]
    let floors: [RoomSurface]
    let plan: VentWallPlan
    /// The middle of the floor seen from above (x, z).
    let middle: SIMD2<Float>

    init?(geometry: RoomGeometry?) {
        guard let geometry, let low = geometry.boundsMin, let high = geometry.boundsMax,
              SpatialMath.isFinite(low), SpatialMath.isFinite(high) else { return nil }
        walls = geometry.surfaces.filter { $0.kind == .wall && $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        floors = geometry.surfaces.filter { $0.kind == .floor && $0.worldCorners.allSatisfy(SpatialMath.isFinite) }
        guard !walls.isEmpty || !floors.isEmpty else { return nil }
        floorY = geometry.floorY
        highestCeilingY = geometry.ceilingY
        plan = VentWallPlan(walls: walls)
        let box = AirflowBox(minimum: low, maximum: high)
        middle = AirflowWallOutline(walls: walls).floorMiddle(in: box) ?? SIMD2((low.x + high.x) / 2, (low.z + high.z) / 2)
    }

    private var tolerance: Float { VentIntoRoomConstants.outsideToleranceMeters }
    private var standoff: Float { VentIntoRoomConstants.standoffMeters }

    private static func flat(_ point: SIMD3<Float>) -> SIMD2<Float> { SIMD2(point.x, point.z) }

    func ceilingY(at point: SIMD3<Float>) -> Float? {
        plan.ceiling(at: Self.flat(point)) ?? highestCeilingY
    }

    /// Which ways `point` is outside, and whether it would be outside the walls of an outline that doesn't
    /// close (then it is not moved at all). Two walls or fewer judge nothing sideways.
    func judge(_ point: SIMD3<Float>) -> (sides: [VentOutsideSide], outlineOpen: Bool) {
        var sides: [VentOutsideSide] = []
        var outlineOpen = false
        let flat = Self.flat(point)
        if plan.segments.count >= 3, plan.distance(flat) > tolerance, plan.isClearlyOutside(flat) {
            if plan.isClosed { sides.append(.outsideWalls) } else { outlineOpen = true }
        }
        if let ceilingY = ceilingY(at: point), point.y > ceilingY + tolerance { sides.append(.aboveCeiling) }
        if let floorY, point.y < floorY - tolerance { sides.append(.belowFloor) }
        return (sides, outlineOpen)
    }

    /// How far outside the walls `point` is seen from above, 0 when it isn't.
    private func outsideWallsDistance(_ point: SIMD3<Float>, outside: [VentOutsideSide]) -> Float {
        outside.contains(.outsideWalls) ? plan.distance(Self.flat(point)) : 0
    }

    /// Fix round 1: the surface by where the vent is. The nearest of the ceiling, a wall and the floor (each as
    /// far as the vent is from the part of it inside the room); within `surfaceTieMeters` of the nearest, the
    /// vent's own facing decides. Nil when the room model has none of them.
    func surface(for point: SIMD3<Float>, facing: VentMountSurface, outside: [VentOutsideSide]) -> VentMountSurface? {
        let sideways = outsideWallsDistance(point, outside: outside)
        var distances: [(VentMountSurface, Float)] = []
        if let ceilingY = ceilingY(at: point) { distances.append((.ceiling, simd_length(SIMD2(sideways, point.y - ceilingY)))) }
        if let floorY { distances.append((.floor, simd_length(SIMD2(sideways, point.y - floorY)))) }
        if let wall = walls.map({ simd_distance(point, Self.nearestPoint(on: $0, to: point, margin: 0)) }).min() { distances.append((.wall, wall)) }
        guard let nearest = distances.min(by: { $0.1 < $1.1 }) else { return nil }
        let tied = distances.filter { $0.1 <= nearest.1 + VentIntoRoomConstants.surfaceTieMeters }.map(\.0)
        return tied.contains(facing) ? facing : nearest.0
    }

    /// Where a vent goes on `surface`: the point just in front of the nearest point of it, the direction into the
    /// room there, and how far the saved place was from the surface. Nil when the room model has no such surface.
    func place(_ point: SIMD3<Float>, on surface: VentMountSurface, outside: [VentOutsideSide]) -> (point: SIMD3<Float>, inward: SIMD3<Float>, surfaceDistance: Float)? {
        let sideways = outsideWallsDistance(point, outside: outside)
        switch surface {
        case .ceiling:
            let flat = outside.contains(.outsideWalls) ? flatInside(point) : Self.flat(point)
            guard let ceilingHere = ceilingY(at: SIMD3(flat.x, point.y, flat.y)), let ceilingThere = ceilingY(at: point) else { return nil }
            let distance = simd_length(SIMD2(sideways, point.y - ceilingThere))
            return (SIMD3(flat.x, ceilingHere - standoff, flat.y), SIMD3(0, -1, 0), distance)
        case .floor:
            guard let floorY else { return nil }
            let flat = outside.contains(.outsideWalls) ? flatInside(point) : Self.flat(point)
            let distance = floors.isEmpty
                ? simd_length(SIMD2(sideways, point.y - floorY))
                : floors.map { simd_distance(point, Self.nearestPoint(on: $0, to: point, margin: 0)) }.min() ?? .infinity
            return (SIMD3(flat.x, floorY + standoff, flat.y), SIMD3(0, 1, 0), distance)
        case .wall:
            let nearest = walls.map { wall in (wall: wall, point: Self.nearestPoint(on: wall, to: point, margin: standoff)) }
                .min { simd_distance(point, $0.point) < simd_distance(point, $1.point) }
            guard let nearest else { return nil }
            let inward = inwardNormal(of: nearest.wall, at: nearest.point)
            var target = nearest.point + inward * standoff
            if let floorY { target.y = max(target.y, floorY + standoff) }
            if let ceilingY = ceilingY(at: target) { target.y = min(target.y, ceilingY - standoff) }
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
        let flat = Self.flat(point)
        guard plan.isClosed, !plan.isInside(flat), let foot = plan.nearestFoot(flat) else { return flat }
        let length = simd_distance(flat, foot)
        if length > AirflowConstants.degenerateLength {
            let away = (flat - foot) / length
            for inset in [standoff, 2 * standoff, 0.02, 0.05, 0.1, 0.25] {
                let candidate = foot - away * inset
                if plan.isInside(candidate) { return candidate }
            }
        }
        let toMiddle = middle - flat
        let total = simd_length(toMiddle)
        guard total > AirflowConstants.degenerateLength else { return middle }
        let step: Float = 0.02
        var travelled = step
        while travelled < total {
            let candidate = flat + toMiddle / total * travelled
            if plan.isInside(candidate) { return candidate + toMiddle / total * standoff }
            travelled += step
        }
        return middle
    }

    /// The wall's normal on the room's side: the side that is inside the walls, or else the one toward the
    /// middle of the floor.
    func inwardNormal(of wall: RoomSurface, at point: SIMD3<Float>) -> SIMD3<Float> {
        var normal = wall.worldNormal
        normal.y = 0
        guard let unit = VentDirectionFrame.unit(normal) else {
            return VentDirectionFrame.unit(SIMD3(middle.x - point.x, 0, middle.y - point.z)) ?? SIMD3(0, 0, 1)
        }
        if plan.isClosed {
            let front = plan.isInside(Self.flat(point + unit * 0.1))
            let back = plan.isInside(Self.flat(point - unit * 0.1))
            if front != back { return front ? unit : -unit }
        }
        return simd_dot(unit, SIMD3(middle.x - point.x, 0, middle.y - point.z)) >= 0 ? unit : -unit
    }

    /// The nearest point of a surface rectangle to `point`, kept `margin` in from its edges where it is wide enough.
    static func nearestPoint(on surface: RoomSurface, to point: SIMD3<Float>, margin: Float) -> SIMD3<Float> {
        let matrix = surface.transform.simdMatrix
        let local = matrix.inverse * SIMD4<Float>(point, 1)
        let x = clamp(local.x, half: surface.dimensions.x / 2, margin: margin)
        let y = clamp(local.y, half: surface.dimensions.y / 2, margin: margin)
        let world = matrix * SIMD4<Float>(x, y, 0, 1)
        return SIMD3(world.x, world.y, world.z)
    }

    private static func clamp(_ value: Float, half: Float, margin: Float) -> Float {
        let limit = max(half - margin, 0)
        return min(max(value, -limit), limit)
    }
}
