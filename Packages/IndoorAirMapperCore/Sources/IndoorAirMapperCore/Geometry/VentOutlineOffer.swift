import Foundation
import simd

/// Where the outline under review came from, and so who set its size. What the app measured and
/// what the user set are never mixed up.
public enum VentOutlineOrigin: Equatable, Sendable {
    /// Found by the one-tap search in the camera picture.
    case found
    /// The rectangle of the vent the app saw there during the scan (task 36).
    case seen
    /// Task 47: nothing was found, so an outline was offered for the user to pull into shape.
    /// The app did not measure it, whatever the user does with the corners.
    case offered
    /// Review A, I3: found or seen, then pulled into shape by the user. The size is the user's.
    case adjusted

    public var sizeSource: VentSizeSource {
        switch self {
        case .found, .seen: return .measuredByApp
        case .offered, .adjusted: return .userEntered
        }
    }

    /// After a corner was dragged: what the app measured becomes what the user set. An offered
    /// outline stays offered (it was the user's from the start, and says so).
    public var afterCornerMoved: VentOutlineOrigin {
        switch self {
        case .found, .seen, .adjusted: return .adjusted
        case .offered: return .offered
        }
    }
}

/// Task 47: when the one-tap search finds no outline, one is offered instead of the bare form:
/// on the surface the tap hit, in its plane, centered at the tap, turned along the nearest wall,
/// of the size of the vent the app saw there, or of a common size.
public enum VentOutlineOffer {
    /// A square ceiling diffuser is the common vent of a ceiling.
    public static let ceilingSize: (width: Float, height: Float) = (0.30, 0.30)
    /// A register or a grille in a wall or a floor is wider than high.
    public static let wallOrFloorSize: (width: Float, height: Float) = (0.30, 0.15)
    /// A normal within 45 degrees of straight up or down is a floor or a ceiling.
    static let horizontalSurfaceCosine: Float = cos(45 * .pi / 180)

    /// Nil when the tap or the normal is not usable. `seen` is the vent the app saw near the tap;
    /// its size is taken when it is one of a vent (the checks of `VentOutlineMeasurement`).
    public static func outline(tap: SIMD3<Float>, normal: SIMD3<Float>, cameraPosition: SIMD3<Float>, walls: [RoomSurface], seen: HVACCandidate?) -> VentOutline? {
        guard SpatialMath.isFinite(tap), SpatialMath.isFinite(normal), SpatialMath.isFinite(cameraPosition), simd_length(normal) > 1e-6 else { return nil }
        var z = simd_normalize(normal)
        // ARKit's normal may point into the surface: the outline faces the camera.
        if simd_dot(z, cameraPosition - tap) < 0 { z = -z }
        guard let x = direction(at: tap, normal: z, walls: walls) else { return nil }
        let isHorizontal = abs(z.y) >= horizontalSurfaceCosine
        let isCeiling = isHorizontal && z.y < 0
        let plain = isCeiling ? ceilingSize : wallOrFloorSize
        if let seen, let outline = rectangle(tap: tap, x: x, z: z, size: (seen.widthMeters, seen.heightMeters), cameraPosition: cameraPosition) {
            return outline
        }
        return rectangle(tap: tap, x: x, z: z, size: plain, cameraPosition: cameraPosition)
    }

    private static func rectangle(tap: SIMD3<Float>, x: SIMD3<Float>, z: SIMD3<Float>, size: (width: Float, height: Float), cameraPosition: SIMD3<Float>) -> VentOutline? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let y = simd_cross(z, x)
        let w = size.width / 2, h = size.height / 2
        let corners = [tap - x * w + y * h, tap + x * w + y * h, tap + x * w - y * h, tap - x * w - y * h]
        return try? VentOutlineMeasurement.measure(corners: corners, tap: tap, cameraPosition: cameraPosition).get()
    }

    /// Along the nearest wall, laid into the plane of the surface. A vent lies square with the
    /// room, and the walls are what the room model knows of how the room is turned. Without a
    /// wall that gives a direction in the plane: level in a wall, along world X in a floor or ceiling.
    static func direction(at tap: SIMD3<Float>, normal: SIMD3<Float>, walls: [RoomSurface]) -> SIMD3<Float>? {
        let nearest = walls
            .filter { $0.kind == .wall }
            .compactMap { wall -> (direction: SIMD3<Float>, distance: Float)? in
                let matrix = wall.transform.simdMatrix
                let local = matrix.inverse * SIMD4<Float>(tap, 1)
                let dx = max(abs(local.x) - wall.dimensions.x / 2, 0)
                let dy = max(abs(local.y) - wall.dimensions.y / 2, 0)
                let distance = (dx * dx + dy * dy + local.z * local.z).squareRoot()
                let along = SIMD3<Float>(matrix.columns.0.x, 0, matrix.columns.0.z)
                guard distance.isFinite, simd_length(along) > 1e-6 else { return nil }
                return (simd_normalize(along), distance)
            }
            .min { $0.distance < $1.distance }
        if let nearest, let x = InPlaneDirection.unit(nearest.direction, inPlaneWithNormal: normal) { return x }
        return InPlaneDirection.unit(simd_cross(SIMD3(0, 1, 0), normal), inPlaneWithNormal: normal)
            ?? InPlaneDirection.unit(SIMD3(1, 0, 0), inPlaneWithNormal: normal)
            ?? InPlaneDirection.unit(SIMD3(0, 0, 1), inPlaneWithNormal: normal)
    }
}
