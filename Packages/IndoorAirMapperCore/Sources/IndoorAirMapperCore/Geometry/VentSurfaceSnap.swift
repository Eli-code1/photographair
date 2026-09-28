import Foundation
import simd

public enum VentSurfaceSnapConstants {
    /// A vent this close to a surface of the room model lies on it. Wider than the few
    /// centimeters a register stands out from its wall, narrower than a vent in a soffit.
    public static let maximumDistanceMeters: Float = 0.15
    /// The measured normal may lean this far from the surface's normal. A ray that hits the
    /// louvers of a register reads 28 to 32 degrees off the wall in the owner's rooms.
    public static let maximumAngleDegrees: Float = 45
    /// A measured normal that leans more than this from its surface says the air leaves at an
    /// angle, which the direction control offers as a choice "From the measurement".
    public static let meaningfulLeanDegrees: Float = 15
}

/// A vent's plate laid flat on the room model surface it sits on.
public struct VentSurfacePose: Equatable, Sendable {
    public var transform: SpatialTransform
    /// Unit, into the room: the surface's own normal.
    public var normal: SIMD3<Float>
    public var surface: VentMountSurface
    /// The vent's measured normal, unit. It may lean from `normal`.
    public var measuredNormal: SIMD3<Float>

    /// "Shown flat on the wall", for the inspector when the drawn pose is not the stored one.
    public var note: String {
        switch surface {
        case .wall: return "Shown flat on the wall"
        case .floor: return "Shown flat on the floor"
        case .ceiling: return "Shown flat on the ceiling"
        }
    }
}

/// Where a vent's plate is drawn. A measured normal mixes two things: the surface the vent lies
/// on and, for a register whose louvers the placement ray hit, the way its air leaves. The pose
/// follows the surface of the room model; the lean is kept for the direction control.
///
/// Used for drawing and for new placements only. Stored poses are never rewritten by it.
public enum VentSurfaceSnap {
    /// The pose on the surface the vent lies on, or nil when it lies on none (then its own pose
    /// is used): no room model, no measured normal, farther than
    /// `maximumDistanceMeters` from every wall, floor, and ceiling, or leaning more than
    /// `maximumAngleDegrees` from each. Between two surfaces the one nearer in angle wins.
    public static func pose(transform: SpatialTransform, measuredNormal: SIMD3<Float>?, geometry: RoomGeometry?) -> VentSurfacePose? {
        guard let geometry, let measured = VentDirectionFrame.unit(measuredNormal) else { return nil }
        let position = transform.position
        let limit = cos(VentSurfaceSnapConstants.maximumAngleDegrees * .pi / 180)
        var best: (plane: Plane, alignment: Float)?
        for plane in planes(in: geometry) {
            // The side of the surface the vent faces: a RoomPlan wall normal may point either way.
            let normal = simd_dot(plane.normal, measured) >= 0 ? plane.normal : -plane.normal
            let alignment = simd_dot(normal, measured)
            let distance = abs(simd_dot(position - plane.point, normal))
            guard alignment >= limit, distance <= VentSurfaceSnapConstants.maximumDistanceMeters, plane.contains(position) else { continue }
            if best == nil || alignment > (best?.alignment ?? 0) {
                best = (Plane(point: plane.point, normal: normal, surface: plane.surface, contains: plane.contains), alignment)
            }
        }
        guard let best else { return nil }
        let normal = best.plane.normal
        let projected = position - simd_dot(position - best.plane.point, normal) * normal
        let columns = transform.simdMatrix.columns
        let width = SIMD3<Float>(columns.0.x, columns.0.y, columns.0.z)
        // The in-plane turn is kept: local X laid into the surface.
        let inPlane = VentDirectionFrame.unit(width - simd_dot(width, normal) * normal)
        guard let snapped = try? SpatialTransform.planeAligned(center: projected, normal: normal, widthDirection: inPlane) else { return nil }
        return VentSurfacePose(transform: snapped, normal: normal, surface: best.plane.surface, measuredNormal: measured)
    }

    public static func pose(for vent: HVACAnnotation, geometry: RoomGeometry?) -> VentSurfacePose? {
        pose(transform: vent.transform, measuredNormal: vent.surfaceNormal?.simd, geometry: geometry)
    }

    /// The pose a vent is drawn with: flat on its surface, or its own.
    public static func drawnTransform(for vent: HVACAnnotation, geometry: RoomGeometry?) -> SpatialTransform {
        pose(for: vent, geometry: geometry)?.transform ?? vent.transform
    }

    /// The inspector's note, only when the drawn pose differs from the stored one.
    public static func note(for vent: HVACAnnotation, geometry: RoomGeometry?) -> String? {
        guard let pose = pose(for: vent, geometry: geometry) else { return nil }
        let stored = vent.transform.simdMatrix
        let drawn = pose.transform.simdMatrix
        let columns = [(stored.columns.0, drawn.columns.0), (stored.columns.1, drawn.columns.1), (stored.columns.2, drawn.columns.2), (stored.columns.3, drawn.columns.3)]
        // A millimeter or a small fraction of a degree is float noise from saving, not a difference.
        let differs = columns.contains { simd_distance($0.0, $0.1) > 1e-3 }
        return differs ? pose.note : nil
    }

    private struct Plane {
        var point: SIMD3<Float>
        var normal: SIMD3<Float>
        var surface: VentMountSurface
        var contains: (SIMD3<Float>) -> Bool
    }

    private static func planes(in geometry: RoomGeometry) -> [Plane] {
        let margin = VentSurfaceSnapConstants.maximumDistanceMeters
        var planes = geometry.surfaces.filter { $0.kind == .wall || $0.kind == .floor }.map { surface -> Plane in
            let matrix = surface.transform.simdMatrix
            let inverse = matrix.inverse
            let half = SIMD2<Float>(surface.dimensions.x, surface.dimensions.y) / 2 + margin
            return Plane(point: surface.transform.position, normal: surface.worldNormal, surface: surface.kind == .floor ? .floor : .wall) { point in
                let local = inverse * SIMD4<Float>(point, 1)
                return abs(local.x) <= half.x && abs(local.y) <= half.y
            }
        }
        // RoomPlan has no ceiling surface. The ceiling is the plane at the top of the walls.
        if let ceilingY = geometry.ceilingY, let low = geometry.boundsMin, let high = geometry.boundsMax {
            planes.append(Plane(point: SIMD3(0, ceilingY, 0), normal: SIMD3(0, -1, 0), surface: .ceiling) { point in
                point.x >= low.x - margin && point.x <= high.x + margin && point.z >= low.z - margin && point.z <= high.z + margin
            })
        }
        return planes
    }
}
