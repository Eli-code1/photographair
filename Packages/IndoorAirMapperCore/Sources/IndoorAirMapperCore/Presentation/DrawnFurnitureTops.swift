import Foundation
import simd

/// Task b85: the tops of furniture as the review draws it, so a sampler put on a bed sits on the
/// mattress and not at the top of the bed's scanned box (which reaches the top of the headboard).
///
/// The parts come from `FurnitureDesigner.model(category:size:attributes:)`, the same call the
/// scene draws with, placed by the object's transform. A part's top counts when the part stands
/// upright and nothing drawn lies on that spot (the frame under a mattress, a cushion's base).
/// Sides are not in the way, as for the box tops before: a top behind a side is still found.
public enum DrawnFurnitureTops {
    /// An object leaning more than about 45 degrees has no top (as `PlacementTargeting`).
    private static let objectUpCosine: Float = 0.7
    /// A part counts as upright only when it is drawn upright: turned about the vertical, if at all.
    private static let partUpCosine: Float = 0.999
    private static let parallelTolerance: Float = 1e-6
    private static let edgeTolerance: Float = 1e-4
    /// How far above a top another part must reach to cover it.
    private static let coverProbeMeters: Float = 0.005
    /// How far above a point the straight drop down to a top starts.
    private static let dropLiftMeters: Float = 0.001

    /// True when the object stands upright enough to have tops.
    public static func isUpright(_ object: RoomObject) -> Bool {
        upAxis(object.transform.simdMatrix) != nil
    }

    /// The first drawn top of `object` that the ray comes down onto, or nil when it meets none.
    /// `direction` should be of unit length, so `distance` is in meters.
    public static func firstTop(of object: RoomObject, origin: SIMD3<Float>, direction: SIMD3<Float>) -> RoomModelHit? {
        let matrix = object.transform.simdMatrix
        guard SpatialMath.isFinite(origin), SpatialMath.isFinite(direction), let up = upAxis(matrix) else { return nil }
        let inverse = matrix.inverse
        let o4 = inverse * SIMD4<Float>(origin, 1)
        let d4 = inverse * SIMD4<Float>(direction, 0)
        let o = SIMD3<Float>(o4.x, o4.y, o4.z)
        let d = SIMD3<Float>(d4.x, d4.y, d4.z)
        guard d.y < -parallelTolerance else { return nil }
        let parts = FurnitureDesigner.model(category: object.category, size: object.dimensions.simd, attributes: object.attributes ?? []).parts
        var best: (along: Float, local: SIMD3<Float>)?
        for part in parts {
            guard let topY = topHeight(of: part), o.y > topY else { continue }
            let along = (topY - o.y) / d.y
            guard along.isFinite, along > 0 else { continue }
            if let current = best, current.along <= along { continue }
            let local = o + d * along
            guard isOverTop(of: part, local), !isCovered(local, by: parts) else { continue }
            best = (along, local)
        }
        guard let best else { return nil }
        let world = matrix * SIMD4<Float>(best.local, 1)
        let position = SIMD3<Float>(world.x, world.y, world.z)
        guard SpatialMath.isFinite(position) else { return nil }
        return RoomModelHit(position: position, normal: up, target: .object(category: object.category, id: object.id, face: .top), distance: simd_distance(origin, position))
    }

    /// The highest drawn top of `object` straight under `point` (along the object's up), not above it.
    /// `distance` is from `point`.
    public static func topUnder(_ point: SIMD3<Float>, of object: RoomObject) -> RoomModelHit? {
        guard let up = upAxis(object.transform.simdMatrix) else { return nil }
        guard var hit = firstTop(of: object, origin: point + up * dropLiftMeters, direction: -up) else { return nil }
        hit.distance = simd_distance(point, hit.position)
        return hit
    }

    /// True when a drawn part of `object` holds `point`.
    public static func isDrawn(at point: SIMD3<Float>, of object: RoomObject) -> Bool {
        let matrix = object.transform.simdMatrix
        guard SpatialMath.isFinite(point), abs(matrix.determinant) > 1e-9 else { return false }
        let local4 = matrix.inverse * SIMD4<Float>(point, 1)
        let parts = FurnitureDesigner.model(category: object.category, size: object.dimensions.simd, attributes: object.attributes ?? []).parts
        return parts.contains { holds($0, SIMD3(local4.x, local4.y, local4.z)) }
    }

    // MARK: Parts

    private static func upAxis(_ matrix: simd_float4x4) -> SIMD3<Float>? {
        guard abs(matrix.determinant) > 1e-9 else { return nil }
        let column = SIMD3<Float>(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z)
        guard SpatialMath.isFinite(column), simd_length(column) > 1e-9 else { return nil }
        let up = simd_normalize(column)
        return up.y >= objectUpCosine ? up : nil
    }

    private static func rotation(of part: FurniturePart) -> simd_quatf {
        let axisLength = simd_length(part.rotationAxis)
        guard part.rotationRadians.isFinite, axisLength > 1e-9 else { return simd_quatf(angle: 0, axis: SIMD3(0, 1, 0)) }
        return simd_quatf(angle: part.rotationRadians, axis: part.rotationAxis / axisLength)
    }

    /// Half the part's extent along its own axes.
    private static func halfSize(of part: FurniturePart) -> SIMD3<Float> {
        switch part.shape {
        case .box(let size, _): return simd_abs(size) / 2
        case .cylinder(let radius, let height): return SIMD3(abs(radius), abs(height) / 2, abs(radius))
        }
    }

    /// The height of the part's upper face in the object's frame, or nil for a part not drawn upright.
    private static func topHeight(of part: FurniturePart) -> Float? {
        let up = rotation(of: part).act(SIMD3<Float>(0, 1, 0))
        guard up.y >= partUpCosine else { return nil }
        let top = part.position.y + halfSize(of: part).y
        return top.isFinite ? top : nil
    }

    /// The point in the part's own frame.
    private static func partLocal(_ point: SIMD3<Float>, _ part: FurniturePart) -> SIMD3<Float> {
        rotation(of: part).inverse.act(point - part.position)
    }

    /// True when `point` (on the plane of the part's top) lies over that top.
    private static func isOverTop(of part: FurniturePart, _ point: SIMD3<Float>) -> Bool {
        let local = partLocal(point, part)
        let half = halfSize(of: part)
        switch part.shape {
        case .box:
            return abs(local.x) <= half.x + edgeTolerance && abs(local.z) <= half.z + edgeTolerance
        case .cylinder:
            return local.x * local.x + local.z * local.z <= (half.x + edgeTolerance) * (half.x + edgeTolerance)
        }
    }

    /// True when a drawn part lies on the spot just above `point`, so a top there is hidden.
    private static func isCovered(_ point: SIMD3<Float>, by parts: [FurniturePart]) -> Bool {
        let probe = point + SIMD3<Float>(0, coverProbeMeters, 0)
        return parts.contains { holds($0, probe) }
    }

    /// True when `point`, in the object's frame, lies inside the part.
    private static func holds(_ part: FurniturePart, _ point: SIMD3<Float>) -> Bool {
        let local = partLocal(point, part)
        let half = halfSize(of: part)
        switch part.shape {
        case .box:
            return abs(local.x) < half.x && abs(local.y) < half.y && abs(local.z) < half.z
        case .cylinder:
            return abs(local.y) < half.y && local.x * local.x + local.z * local.z < half.x * half.x
        }
    }
}
