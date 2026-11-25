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
    /// Task b111: the vent's saved tilt when the plate is drawn tilted (`HVACAnnotation.plateTiltDegrees`), nil
    /// when it is drawn flat.
    public var tiltDegrees: Int?
    /// Unit, into the room: the way the drawn plate faces. The surface's normal for a flat plate; turned by the
    /// tilt toward the measured normal for a tilted one.
    public var plateNormal: SIMD3<Float>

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
/// Used for drawing and for new placements, and (the vent bug hunt of build 96) for the place a flat vent found by
/// the scan is saved at. Stored poses are never rewritten by it afterwards. Task b111: a vent the
/// scan found leaning more than `meaningfulLeanDegrees` from its surface is saved with that lean as its tilt
/// (`measuredTiltDegrees`), and its plate is drawn turned by it.
public enum VentSurfaceSnap {
    /// The pose on the surface the vent lies on, or nil when it lies on none (then its own pose
    /// is used): no room model, no measured normal, farther than
    /// `maximumDistanceMeters` from every wall, floor, and ceiling, or leaning more than
    /// `maximumAngleDegrees` from each. Between two surfaces the one nearer in angle wins.
    /// Task b115: `slantedAtAWallFoot` is for a vent whose facing the scan measured at its corners (one being saved
    /// from the scan, or one saved with a tilt). Such a vent low on a wall that slants out of it
    /// (`SlantedWallFootVent`) lies on that wall's foot, however far up it faces. Any other vent is laid as before.
    /// `widthMeters` and `heightMeters` are the vent's sides, for the wall foot's test that the grille lies in the room.
    public static func pose(transform: SpatialTransform, measuredNormal: SIMD3<Float>?, geometry: RoomGeometry?, slantedAtAWallFoot: Bool = false, widthMeters: Double? = nil, heightMeters: Double? = nil) -> VentSurfacePose? {
        guard let geometry, let measured = VentDirectionFrame.unit(measuredNormal) else { return nil }
        let position = transform.position
        let limit = cos(VentSurfaceSnapConstants.maximumAngleDegrees * .pi / 180)
        var best: (plane: Plane, alignment: Float)?
        let plate = SlantedWallFootVent.Plate(transform: transform, widthMeters: widthMeters, heightMeters: heightMeters)
        if slantedAtAWallFoot, let wall = SlantedWallFootVent.wall(center: position, normal: measured, plate: plate, geometry: geometry) {
            let plane = Plane(point: wall.surface.transform.position, normal: wall.normal, surface: .wall) { _ in true }
            best = (plane, simd_dot(wall.normal, measured))
        }
        // Audit GEOM-6: every surface is looked at, so the one nearer in angle wins whatever the order of the file
        // (`for ... where best == nil` stopped at the first one that fit).
        for plane in best == nil ? planes(in: geometry) : [] {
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
        return VentSurfacePose(transform: snapped, normal: normal, surface: best.plane.surface, measuredNormal: measured, plateNormal: normal)
    }

    /// Task b111: the tilt a vent the scan found is saved with: how far its measured normal leans from the surface
    /// it lies on, in whole degrees, when that is more than `meaningfulLeanDegrees` (the direction control's
    /// rule). Nil when it leans less, or lies on no surface of the room model. Fix round 2: rounded first, so a
    /// saved tilt is always more than 15.
    /// Task b115: a vent the scan found is measured at its corners (the caller's test), so a slanted face low on a
    /// wall leans from that wall.
    public static func measuredTiltDegrees(transform: SpatialTransform, measuredNormal: SIMD3<Float>?, geometry: RoomGeometry?, widthMeters: Double? = nil, heightMeters: Double? = nil) -> Int? {
        guard let pose = pose(transform: transform, measuredNormal: measuredNormal, geometry: geometry, slantedAtAWallFoot: true, widthMeters: widthMeters, heightMeters: heightMeters) else { return nil }
        return wholeLean(of: pose)
    }

    /// The lean of the measured normal from the surface, in whole degrees, when it is more than
    /// `meaningfulLeanDegrees`.
    private static func wholeLean(of pose: VentSurfacePose) -> Int? {
        let lean = Int((acos(min(1, simd_dot(pose.normal, pose.measuredNormal))) * 180 / .pi).rounded())
        return Float(lean) > VentSurfaceSnapConstants.meaningfulLeanDegrees ? lean : nil
    }

    public static func measuredTiltDegrees(for vent: HVACAnnotation, geometry: RoomGeometry?) -> Int? {
        measuredTiltDegrees(transform: vent.transform, measuredNormal: vent.surfaceNormal?.simd, geometry: geometry, widthMeters: vent.widthMeters, heightMeters: vent.heightMeters)
    }

    /// The pose the vent is drawn with on its surface: flat, or, for a vent saved with a tilt, turned to face its
    /// measurement. Fix round 2 (review finding 4): the turn is the measurement's lean from today's room model, and
    /// a vent whose measurement no longer leans more than 15 degrees from it (a new scan turned the wall) is flat.
    /// Task b115: a vent saved with a tilt was measured at its corners, so a slanted face low on a wall is laid on
    /// that wall's foot; a vent without one is laid exactly as before.
    public static func pose(for vent: HVACAnnotation, geometry: RoomGeometry?) -> VentSurfacePose? {
        let measuredAtItsCorners = vent.plateTiltDegrees != nil
        guard let flat = pose(
            transform: vent.transform, measuredNormal: vent.surfaceNormal?.simd, geometry: geometry,
            slantedAtAWallFoot: measuredAtItsCorners, widthMeters: vent.widthMeters, heightMeters: vent.heightMeters
        ) else { return nil }
        guard let tilt = vent.plateTiltDegrees, tilt > 0, wholeLean(of: flat) != nil else { return flat }
        return tilted(flat, label: tilt, widthMeters: vent.widthMeters, heightMeters: vent.heightMeters) ?? flat
    }

    /// Task b111: the flat plate turned to face the measured normal, about the line through its
    /// center across the lean. The center then moves out from the surface by as much as the plate's back edge
    /// went behind it, so the edge rests on the surface and no part of the plate is inside the wall or ceiling.
    /// Nil when the measured normal shows no way to lean.
    /// `label` is the saved tilt the pose carries.
    private static func tilted(_ flat: VentSurfacePose, label: Int, widthMeters: Double?, heightMeters: Double?) -> VentSurfacePose? {
        let normal = flat.normal
        guard let lean = VentDirectionFrame.unit(flat.measuredNormal - simd_dot(flat.measuredNormal, normal) * normal) else { return nil }
        let radians = acos(min(1, simd_dot(normal, flat.measuredNormal)))
        // Turning about normal x lean takes the normal toward the lean.
        let turn = simd_quatf(angle: radians, axis: simd_normalize(simd_cross(normal, lean)))
        let columns = flat.transform.simdMatrix.columns
        let width = SIMD3<Float>(columns.0.x, columns.0.y, columns.0.z)
        let height = SIMD3<Float>(columns.1.x, columns.1.y, columns.1.z)
        func side(_ value: Double?) -> Float {
            guard let value, value.isFinite, value > 0 else { return 0 }
            return Float(value)
        }
        let halfAcross = (abs(simd_dot(lean, width)) * side(widthMeters) + abs(simd_dot(lean, height)) * side(heightMeters)) / 2
        let center = flat.transform.position + normal * halfAcross * sin(radians)
        var matrix = simd_float4x4(turn) * flat.transform.simdMatrix
        matrix.columns.3 = SIMD4<Float>(center, 1)
        guard let transform = try? SpatialTransform(validating: matrix) else { return nil }
        var pose = flat
        pose.transform = transform
        pose.tiltDegrees = label
        pose.plateNormal = turn.act(normal)
        return pose
    }

    /// The pose a vent is drawn with: flat on its surface, or its own.
    public static func drawnTransform(for vent: HVACAnnotation, geometry: RoomGeometry?) -> SpatialTransform {
        pose(for: vent, geometry: geometry)?.transform ?? vent.transform
    }

    /// Review S7 of task 104: the pose a vent is drawn with in the camera. Turned as on its surface (flat, or with its
    /// saved tilt), as Review in 3D draws it, but at its saved place: that place came from the camera on the real
    /// grille, and the room model's surface can lie several centimetres from the real one. So the camera never moves
    /// a vent onto the model's wall, away from where its picture put it. Its own pose when it lies on no surface.
    public static func cameraTransform(for vent: HVACAnnotation, geometry: RoomGeometry?) -> SpatialTransform {
        guard let pose = pose(for: vent, geometry: geometry) else { return vent.transform }
        var matrix = pose.transform.simdMatrix
        matrix.columns.3 = vent.transform.simdMatrix.columns.3
        return (try? SpatialTransform(validating: matrix)) ?? vent.transform
    }

    /// The inspector's note, only when the drawn pose differs from the stored one. A tilted plate is drawn as the
    /// scan measured it, so it has none (task b111).
    public static func note(for vent: HVACAnnotation, geometry: RoomGeometry?) -> String? {
        guard let pose = pose(for: vent, geometry: geometry), pose.tiltDegrees == nil else { return nil }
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
