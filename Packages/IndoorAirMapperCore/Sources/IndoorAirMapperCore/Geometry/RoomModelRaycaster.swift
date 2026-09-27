import Foundation
import simd

/// Which face of an object box a ray hit, judged by the face's world normal.
public enum RoomObjectFace: String, Sendable {
    case top, side, bottom
}

/// What a tap on the saved room model landed on.
public enum RoomModelHitTarget: Hashable, Sendable {
    case surface(kind: SurfaceKind, id: UUID)
    /// RoomPlan reports no ceiling surface. See `RoomModelRaycaster`.
    case ceiling
    case object(category: String, id: UUID, face: RoomObjectFace)
}

public struct RoomModelHit: Equatable, Sendable {
    public var position: SIMD3<Float>
    /// Unit length, pointing back toward the ray origin (the side of the surface the camera sees).
    public var normal: SIMD3<Float>
    public var target: RoomModelHitTarget
    /// Meters from the ray origin.
    public var distance: Float

    public init(position: SIMD3<Float>, normal: SIMD3<Float>, target: RoomModelHitTarget, distance: Float) {
        self.position = position
        self.normal = normal
        self.target = target
        self.distance = distance
    }
}

/// A ray against the stored room model, for placing annotations in the 3D review without AR.
///
/// Every `RoomSurface` is a rectangle in the local XY plane of its transform (normal local Z), and
/// every `RoomObject` is an oriented box with all six faces. Doors (open or closed), windows, and
/// plain openings are hit like any other surface: they are drawn as solid panels in the review, so
/// a tap on one lands where the person sees it.
///
/// RoomPlan never reports a ceiling surface, so the ceiling is the top edge of the walls
/// (`RoomGeometry.ceilingY`) over the room's bounding footprint. It is hit only from below: the
/// review does not draw it, and a camera looking down into the room must reach the floor and the
/// furniture through it.
public enum RoomModelRaycaster {
    /// Hits closer than this are ignored, so a ray that starts on a surface does not hit that surface.
    private static let minimumDistance: Float = 1e-4
    /// Hits closer together than this count as the same distance (a window inside its wall).
    private static let tieDistance: Float = 1e-3
    /// Below this, a ray counts as parallel to a plane or slab.
    private static let parallelTolerance: Float = 1e-7
    /// Tolerance on rectangle and box edges, so a ray through an edge still hits.
    private static let edgeTolerance: Float = 1e-5
    /// A face whose normal is within about 45 degrees of straight up is a top, of straight down a bottom.
    private static let horizontalFaceCosine: Float = 0.7

    /// The nearest hit in front of `origin`, or nil when the ray hits nothing or is not usable.
    public static func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>, in geometry: RoomGeometry) -> RoomModelHit? {
        guard SpatialMath.isFinite(origin), SpatialMath.isFinite(direction), simd_length(direction) > 1e-9 else { return nil }
        let unit = simd_normalize(direction)
        var best: RoomModelHit?
        func consider(_ candidate: RoomModelHit?) {
            guard let candidate else { return }
            if let current = best, !isPreferred(candidate, over: current) { return }
            best = candidate
        }
        for surface in geometry.surfaces {
            consider(hit(surface, origin: origin, direction: unit))
        }
        for object in geometry.objects {
            consider(hit(object, origin: origin, direction: unit))
        }
        consider(ceilingHit(geometry, origin: origin, direction: unit))
        return best
    }

    // MARK: Ordering

    private static func isPreferred(_ candidate: RoomModelHit, over current: RoomModelHit) -> Bool {
        if candidate.distance < current.distance - tieDistance { return true }
        if candidate.distance > current.distance + tieDistance { return false }
        return priority(candidate.target) > priority(current.target)
    }

    /// At the same distance the more specific thing wins: a window over the wall it sits in, a
    /// table top over the floor it stands on.
    private static func priority(_ target: RoomModelHitTarget) -> Int {
        switch target {
        case .object: return 3
        case .surface(let kind, _):
            switch kind {
            case .door, .window, .opening: return 2
            case .wall, .floor: return 1
            }
        case .ceiling: return 0
        }
    }

    // MARK: Surfaces

    private static func hit(_ surface: RoomSurface, origin: SIMD3<Float>, direction: SIMD3<Float>) -> RoomModelHit? {
        let halfWidth = surface.dimensions.x / 2
        let halfHeight = surface.dimensions.y / 2
        guard halfWidth.isFinite, halfHeight.isFinite, halfWidth > 0, halfHeight > 0 else { return nil }
        let worldNormal = surface.worldNormal
        guard simd_length(worldNormal) > 0 else { return nil }
        guard let (localOrigin, localDirection) = toLocal(surface.transform, origin: origin, direction: direction),
              abs(localDirection.z) > parallelTolerance else { return nil }

        let distance = -localOrigin.z / localDirection.z
        guard distance.isFinite, distance > minimumDistance else { return nil }
        let local = localOrigin + localDirection * distance
        guard abs(local.x) <= halfWidth + edgeTolerance, abs(local.y) <= halfHeight + edgeTolerance else { return nil }

        let facing = simd_dot(worldNormal, direction) > 0 ? -worldNormal : worldNormal
        return RoomModelHit(position: origin + direction * distance, normal: facing, target: .surface(kind: surface.kind, id: surface.id), distance: distance)
    }

    // MARK: Objects

    /// Slab test in the box's own frame. A ray starting inside the box ignores it: from inside,
    /// the review shows no faces to place anything on.
    private static func hit(_ object: RoomObject, origin: SIMD3<Float>, direction: SIMD3<Float>) -> RoomModelHit? {
        let half = object.dimensions.simd / 2
        guard SpatialMath.isFinite(half), half.x > 0, half.y > 0, half.z > 0 else { return nil }
        guard let (localOrigin, localDirection) = toLocal(object.transform, origin: origin, direction: direction) else { return nil }
        if abs(localOrigin.x) < half.x, abs(localOrigin.y) < half.y, abs(localOrigin.z) < half.z { return nil }

        var entry = -Float.infinity
        var exit = Float.infinity
        var entryAxis = 0
        for axis in 0..<3 {
            let start = localOrigin[axis]
            let step = localDirection[axis]
            let extent = half[axis] + edgeTolerance
            if abs(step) < parallelTolerance {
                if abs(start) > extent { return nil }
                continue
            }
            let near = min((-extent - start) / step, (extent - start) / step)
            let far = max((-extent - start) / step, (extent - start) / step)
            if near > entry {
                entry = near
                entryAxis = axis
            }
            exit = min(exit, far)
        }
        guard entry.isFinite, entry <= exit, entry > minimumDistance else { return nil }

        var localNormal = SIMD3<Float>(repeating: 0)
        localNormal[entryAxis] = localDirection[entryAxis] > 0 ? -1 : 1
        guard let normal = worldNormal(localNormal, of: object.transform) else { return nil }
        let face: RoomObjectFace = normal.y >= horizontalFaceCosine ? .top : (normal.y <= -horizontalFaceCosine ? .bottom : .side)
        return RoomModelHit(position: origin + direction * entry, normal: normal, target: .object(category: object.category, id: object.id, face: face), distance: entry)
    }

    // MARK: Ceiling

    private static func ceilingHit(_ geometry: RoomGeometry, origin: SIMD3<Float>, direction: SIMD3<Float>) -> RoomModelHit? {
        guard let ceilingY = geometry.ceilingY, let low = geometry.boundsMin, let high = geometry.boundsMax,
              origin.y < ceilingY, direction.y > parallelTolerance else { return nil }
        let distance = (ceilingY - origin.y) / direction.y
        guard distance.isFinite, distance > minimumDistance else { return nil }
        let point = origin + direction * distance
        guard point.x >= low.x - edgeTolerance, point.x <= high.x + edgeTolerance,
              point.z >= low.z - edgeTolerance, point.z <= high.z + edgeTolerance else { return nil }
        return RoomModelHit(position: SIMD3<Float>(point.x, ceilingY, point.z), normal: SIMD3<Float>(0, -1, 0), target: .ceiling, distance: distance)
    }

    // MARK: Frames

    /// The ray in the local frame of `transform`. The parameter along the ray is the same in both
    /// frames, so a local hit distance is the world distance for a unit world direction.
    private static func toLocal(_ transform: SpatialTransform, origin: SIMD3<Float>, direction: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>)? {
        let inverse = transform.simdMatrix.inverse
        let o = inverse * SIMD4<Float>(origin, 1)
        let d = inverse * SIMD4<Float>(direction, 0)
        let localOrigin = SIMD3<Float>(o.x, o.y, o.z)
        let localDirection = SIMD3<Float>(d.x, d.y, d.z)
        guard SpatialMath.isFinite(localOrigin), SpatialMath.isFinite(localDirection) else { return nil }
        return (localOrigin, localDirection)
    }

    /// Normals transform by the inverse transpose, which stays correct if a box was ever stored with scale.
    private static func worldNormal(_ local: SIMD3<Float>, of transform: SpatialTransform) -> SIMD3<Float>? {
        let world = transform.simdMatrix.inverse.transpose * SIMD4<Float>(local, 0)
        let normal = SIMD3<Float>(world.x, world.y, world.z)
        guard SpatialMath.isFinite(normal), simd_length(normal) > 1e-9 else { return nil }
        return simd_normalize(normal)
    }
}
