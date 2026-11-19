import Foundation
import simd

public enum VentDirectionConstants {
    /// A vent whose normal points more than this far up or down (cosine to world up) sits on the
    /// floor or the ceiling. Below it the vent is on a wall. About 45 degrees, so a sloped
    /// ceiling still counts as a ceiling.
    public static let horizontalSurfaceMinimumVerticalShare: Float = 0.7
    /// "Out and down", "Out and up", and "Up and to one side" lean this far from straight out.
    public static let tiltDegrees: Float = 45
    /// "Along the wall" leaves this far from straight out: nearly along the wall, since air from a
    /// grille cannot start exactly parallel to it.
    public static let alongWallDegrees: Float = 75
    /// A stored direction within this angle of a choice's direction is shown as that choice.
    /// Wider than float noise from saving, narrower than half the 45 degrees between dial positions.
    public static let matchToleranceDegrees: Float = 10
    /// The dial shows at most this many walls, the nearest ones.
    public static let maximumLandmarks = 4
}

/// The directions one vent's choices are built from: its surface, the normal into the room, and
/// the dial's top and right.
///
/// On a ceiling or the floor the dial is a plan view seen from above: its top is the vent's own
/// width axis laid flat (RoomPlan and the detector align it with the vent edges, and those
/// usually run along the walls), and its right is `top x worldUp`, the right hand side of a map
/// with that top. On a wall the dial is seen from the room facing the wall: top is up and right
/// is the right hand of a person facing the wall. The frame depends only on the vent, never on
/// the room model, so a stored direction reads back as the same dial position after a rescan.
public struct VentDirectionFrame: Equatable, Sendable {
    public var surface: VentMountSurface
    public var normal: SIMD3<Float>
    public var dialTop: SIMD3<Float>
    public var dialRight: SIMD3<Float>

    private static let worldUp = SIMD3<Float>(0, 1, 0)

    public init(vent: HVACAnnotation) {
        let columns = vent.transform.simdMatrix.columns
        let localX = SIMD3<Float>(columns.0.x, columns.0.y, columns.0.z)
        // Without a measured normal the vent is taken as a ceiling vent, the usual supply, and
        // the pose (translation only in that case) says nothing about its surface.
        self.init(normal: vent.surfaceNormal?.simd, widthAxis: localX)
    }

    /// `surface` names the surface when it is known (fix round 2: a tilted plate keeps the surface it lies on);
    /// nil reads it from the normal.
    public init(normal measuredNormal: SIMD3<Float>?, widthAxis: SIMD3<Float>, surface known: VentMountSurface? = nil) {
        let up = Self.worldUp
        let normal = Self.unit(measuredNormal) ?? -up
        let vertical = simd_dot(normal, up)
        let read: VentMountSurface = abs(vertical) >= VentDirectionConstants.horizontalSurfaceMinimumVerticalShare ? (vertical < 0 ? .ceiling : .floor) : .wall
        let surface = known ?? read
        if surface != .wall {
            self.surface = surface
            let flatWidth = Self.unit(SIMD3(widthAxis.x, 0, widthAxis.z)) ?? SIMD3<Float>(1, 0, 0)
            dialTop = flatWidth
            dialRight = simd_normalize(simd_cross(flatWidth, up))
        } else {
            self.surface = .wall
            dialTop = Self.unit(up - vertical * normal) ?? up
            dialRight = simd_normalize(simd_cross(-normal, dialTop))
        }
        self.normal = normal
    }

    /// The direction in the room of a dial position, in the dial's plane.
    public func direction(of position: VentDialPosition) -> SIMD3<Float> {
        let point = position.dialPoint
        return simd_normalize(point.y * dialTop + point.x * dialRight)
    }

    /// A direction in the room seen on the dial: x to the right, y to the top. Not normalized.
    public func dialPoint(of direction: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2(simd_dot(direction, dialRight), simd_dot(direction, dialTop))
    }

    static func unit(_ vector: SIMD3<Float>?) -> SIMD3<Float>? {
        guard let vector, SpatialMath.isFinite(vector) else { return nil }
        let length = simd_length(vector)
        guard length > 1e-6 else { return nil }
        return vector / length
    }
}
