import Foundation
import simd

public enum VentPlateDrawingConstants {
    /// How thick Review in 3D draws a vent's plate.
    public static let plateDepthMeters: Float = 0.03
    /// How thick Review in 3D draws the walls and the floor, centered on each surface.
    public static let surfaceThicknessMeters: Float = 0.02
    /// The plate's back rests this far in front of the drawn surface, and its edges this far from a wall it runs
    /// into, so nothing of the room is drawn through it.
    public static let gapMeters: Float = 0.004
    /// A plate is slid out of a wall by at most its longer side and this much. Farther, it is not crossing the wall
    /// but on its other side, and is left where it is.
    public static let slideMarginMeters: Float = 0.05
}

/// Task 103 (the owner, build 97: "one of the supply vents is not clearly displayed/visible within the model"; their
/// rule: a kept vent is always clearly visible in Review in 3D). Where Review in 3D draws a vent's plate.
///
/// The plate's pose on its surface (`VentSurfaceSnap.drawnTransform`, which the export also writes) is centered on
/// the surface itself. Review in 3D draws the walls and the floor as slabs 2 cm thick around that same plane, so half
/// of a 3 cm plate was inside the opaque floor or the wall. A floor register the scan saves at the foot of a wall,
/// with its middle a few millimeters behind the wall (within the 1 cm the move into the room allows), had most of its
/// 10 cm width behind the wall as well: from inside the room only a thin blue line was left. Only the drawing moves:
/// the plate is lifted so its back rests on the drawn surface, and slid out of any wall (or below the floor) it
/// crosses, by no more than its own size. The saved place, the export and the airflow keep the vent's own pose.
public enum VentPlateDrawing {
    /// Review of task 103 (should-fix 1): the room as far as drawing vents is concerned, built once per scene. The
    /// room's vent model walks a grid over the whole floor, so building it for every vent (twice, for the plate and its
    /// label) made each scene build on the main thread slower in a big room with many vents.
    public struct Room {
        let geometry: RoomGeometry?
        let model: VentRoomModel?

        public init(geometry: RoomGeometry?) {
            self.geometry = geometry
            model = VentRoomModel(geometry: geometry)
        }
    }

    /// Where a vent's plate is drawn and where its label stands, from one look at the room.
    public struct Drawn: Equatable, Sendable {
        public var transform: SpatialTransform
        /// See `labelAnchor(for:geometry:)`.
        public var labelAnchor: SIMD3<Float>
    }

    public static func drawn(for vent: HVACAnnotation, in room: Room) -> Drawn {
        let transform = transform(for: vent, geometry: room.geometry, model: room.model)
        let matrix = transform.simdMatrix
        let middle = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        let top = corners(matrix, size: plateSize(of: vent)).map(\.y).max() ?? middle.y
        return Drawn(transform: transform, labelAnchor: SIMD3(middle.x, top, middle.z))
    }

    /// Review S7 of task 104: where the camera draws a vent's plate and its label. The camera draws over the real room,
    /// not over the model's slabs, so the plate keeps its saved place (it came from the camera on the real grille) and
    /// takes only the turn of its surface (`VentSurfaceSnap.cameraTransform`); the label stands on that plate's
    /// highest point, as in Review in 3D.
    public static func drawnInTheCamera(for vent: HVACAnnotation, in room: Room) -> Drawn {
        let transform = VentSurfaceSnap.cameraTransform(for: vent, geometry: room.geometry)
        let matrix = transform.simdMatrix
        let middle = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        let top = corners(matrix, size: plateSize(of: vent)).map(\.y).max() ?? middle.y
        return Drawn(transform: transform, labelAnchor: SIMD3(middle.x, top, middle.z))
    }

    public static func transform(for vent: HVACAnnotation, geometry: RoomGeometry?) -> SpatialTransform {
        drawn(for: vent, in: Room(geometry: geometry)).transform
    }

    private static func transform(for vent: HVACAnnotation, geometry: RoomGeometry?, model: VentRoomModel?) -> SpatialTransform {
        let drawn = VentSurfaceSnap.drawnTransform(for: vent, geometry: geometry)
        // Off every surface (or without a room model) the plate is drawn where it was saved, as before.
        guard let geometry,
              let flat = VentSurfaceSnap.pose(
                transform: vent.transform, measuredNormal: vent.surfaceNormal?.simd, geometry: geometry,
                slantedAtAWallFoot: vent.plateTiltDegrees != nil, widthMeters: vent.widthMeters, heightMeters: vent.heightMeters
              )
        else { return drawn }
        let size = plateSize(of: vent)
        var matrix = drawn.simdMatrix
        let surfacePoint = flat.transform.position
        let half = VentPlateDrawingConstants.surfaceThicknessMeters / 2 + VentPlateDrawingConstants.gapMeters

        // In front of the surface it lies on.
        let behind = (half - (corners(matrix, size: size).map { simd_dot($0 - surfacePoint, flat.normal) }.min() ?? half))
        if behind > 0 { move(&matrix, by: flat.normal * behind) }

        // Out of the floor, then out of a wall it runs into, sliding in its own plane.
        let plateNormal = simd_normalize(SIMD3<Float>(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z))
        let limit = max(size.x, size.y) + VentPlateDrawingConstants.slideMarginMeters
        for _ in 0..<3 {
            var moved = false
            for blocker in blockers(geometry: geometry, model: model, near: matrix, size: size) {
                let slide: SIMD3<Float>
                if blocker.isFloor {
                    // Review of task 103 (should-fix 4): straight up. A slanted face at a wall's foot slid up its own
                    // slope went into the wall, and the wall slid it back down into the floor. Straight up never moves
                    // a plate toward a wall; for a plate standing on a wall it is the same move as before. A plate on
                    // the floor was lifted off it above.
                    guard flat.surface != .floor else { continue }
                    slide = blocker.inward
                } else {
                    slide = blocker.inward - simd_dot(blocker.inward, plateNormal) * plateNormal
                }
                let along = simd_dot(slide, blocker.inward)
                // A surface the plate lies along (its own wall) is never slid out of.
                guard along > 0.25 else { continue }
                let distances = corners(matrix, size: size).map { simd_dot($0 - blocker.point, blocker.inward) }
                guard let nearest = distances.min(), let farthest = distances.max(),
                      nearest < half, farthest > -half else { continue }
                let needed = half - nearest
                let step = slide * (needed / along)
                guard simd_length(step) <= limit else { continue }
                move(&matrix, by: step)
                moved = true
            }
            if !moved { break }
        }
        return (try? SpatialTransform(validating: matrix)) ?? drawn
    }

    /// The plate's sides as Review in 3D draws them: the recorded size, or a 0.4 m square when either side is
    /// missing or not a drawable length.
    public static func plateSize(of vent: HVACAnnotation) -> SIMD3<Float> {
        guard let width = vent.widthMeters.map(Float.init), let height = vent.heightMeters.map(Float.init),
              width.isFinite, height.isFinite, width > 0.01, height > 0.01 else {
            return SIMD3(placeholderSideMeters, placeholderSideMeters, VentPlateDrawingConstants.plateDepthMeters)
        }
        return SIMD3(width, height, VentPlateDrawingConstants.plateDepthMeters)
    }

    /// Whether the vent has a recorded size to draw (otherwise the placeholder square, see-through, with an outline).
    public static func hasRecordedSize(_ vent: HVACAnnotation) -> Bool {
        guard let width = vent.widthMeters, let height = vent.heightMeters else { return false }
        return width.isFinite && height.isFinite && width > 0.01 && height > 0.01
    }

    public static let placeholderSideMeters: Float = 0.4

    /// Task 103: where a vent's label stands in Review in 3D: over the middle of the drawn plate, at its highest point
    /// (a wall vent's top edge, a floor or ceiling vent's upper face), so the label sits on its own plate in every
    /// view instead of on the saved point or the plate's middle.
    public static func labelAnchor(for vent: HVACAnnotation, geometry: RoomGeometry?) -> SIMD3<Float> {
        drawn(for: vent, in: Room(geometry: geometry)).labelAnchor
    }

    /// The label's middle above `labelAnchor`, in the units of the label's screen-scaled group (at scale 1 a label's
    /// text is 9 cm high, `ReviewMarkerScale.designTextHeightMeters`). A label is about 0.14 of these high, so its
    /// bottom stays about 0.04 above the plate: a few points on screen at any zoom. Until task 103 it was 0.22, so
    /// from the far Reset view (scale near 3) a floor vent's label floated half a meter up and was pushed over the
    /// window above it.
    public static let labelMiddleAboveAnchor: Float = 0.11

    /// The eight corners of the drawn plate, in world space.
    public static func corners(_ matrix: simd_float4x4, size: SIMD3<Float>) -> [SIMD3<Float>] {
        var result: [SIMD3<Float>] = []
        for x in [-size.x / 2, size.x / 2] {
            for y in [-size.y / 2, size.y / 2] {
                for z in [-size.z / 2, size.z / 2] {
                    let world = matrix * SIMD4<Float>(x, y, z, 1)
                    result.append(SIMD3(world.x, world.y, world.z))
                }
            }
        }
        return result
    }

    private struct Blocker {
        var point: SIMD3<Float>
        /// Unit, toward the room.
        var inward: SIMD3<Float>
        var isFloor = false
    }

    /// The floor under the room first, then the walls the plate overlaps along their length and height.
    private static func blockers(geometry: RoomGeometry, model: VentRoomModel?, near matrix: simd_float4x4, size: SIMD3<Float>) -> [Blocker] {
        let plate = corners(matrix, size: size)
        let center = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        var result: [Blocker] = []
        if let floorY = geometry.floorY {
            result.append(Blocker(point: SIMD3(0, floorY, 0), inward: SIMD3(0, 1, 0), isFloor: true))
        }
        for wall in geometry.surfaces where wall.kind == .wall {
            let inverse = wall.transform.simdMatrix.inverse
            let local = plate.map { inverse * SIMD4<Float>($0, 1) }
            let halfWidth = wall.dimensions.x / 2, halfHeight = wall.dimensions.y / 2
            guard let lowX = local.map(\.x).min(), let highX = local.map(\.x).max(),
                  let lowY = local.map(\.y).min(), let highY = local.map(\.y).max(),
                  highX > -halfWidth, lowX < halfWidth, highY > -halfHeight, lowY < halfHeight else { continue }
            let foot = VentRoomModel.nearestPoint(on: wall, to: center, margin: 0)
            let inward = model?.inwardNormal(of: wall, at: foot) ?? wall.worldNormal
            guard simd_length(inward) > 0.5 else { continue }
            result.append(Blocker(point: wall.transform.position, inward: simd_normalize(inward)))
        }
        return result
    }

    private static func move(_ matrix: inout simd_float4x4, by offset: SIMD3<Float>) {
        matrix.columns.3 += SIMD4<Float>(offset, 0)
    }
}
