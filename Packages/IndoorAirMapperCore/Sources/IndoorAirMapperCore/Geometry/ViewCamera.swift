import Foundation
import simd

/// A pinhole camera for a view on screen: where a point in the room shows up, and which ray goes
/// through a point of the view. The camera looks along its local -Z with +Y up, as RealityKit's
/// camera does. Screen points are in the view's points, origin at the top left.
public struct ViewCamera: Equatable, Sendable {
    public var cameraToWorld: simd_float4x4
    public var verticalFOVRadians: Float
    public var viewportSize: SIMD2<Float>

    public init(cameraToWorld: simd_float4x4, verticalFOVRadians: Float, viewportSize: SIMD2<Float>) {
        self.cameraToWorld = cameraToWorld
        self.verticalFOVRadians = verticalFOVRadians
        self.viewportSize = viewportSize
    }

    /// A camera at `eye` looking at `target`, world up kept up.
    public static func looking(from eye: SIMD3<Float>, at target: SIMD3<Float>, verticalFOVRadians: Float, viewportSize: SIMD2<Float>) -> ViewCamera {
        let back = simd_normalize(eye - target)
        let upHint: SIMD3<Float> = abs(back.y) > 0.99 ? SIMD3(0, 0, -1) : SIMD3(0, 1, 0)
        let right = simd_normalize(simd_cross(upHint, back))
        let up = simd_cross(back, right)
        let matrix = simd_float4x4(SIMD4(right, 0), SIMD4(up, 0), SIMD4(back, 0), SIMD4(eye, 1))
        return ViewCamera(cameraToWorld: matrix, verticalFOVRadians: verticalFOVRadians, viewportSize: viewportSize)
    }

    public var position: SIMD3<Float> {
        SIMD3(cameraToWorld.columns.3.x, cameraToWorld.columns.3.y, cameraToWorld.columns.3.z)
    }

    public var forward: SIMD3<Float> {
        -simd_normalize(SIMD3(cameraToWorld.columns.2.x, cameraToWorld.columns.2.y, cameraToWorld.columns.2.z))
    }

    private var isUsable: Bool {
        verticalFOVRadians.isFinite && verticalFOVRadians > 0.01 && verticalFOVRadians < .pi
            && viewportSize.x > 0 && viewportSize.y > 0
    }

    private var tanHalf: Float { tan(verticalFOVRadians / 2) }
    private var aspect: Float { viewportSize.x / viewportSize.y }

    /// Nil for a point behind the camera (or on its plane).
    public func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
        guard isUsable else { return nil }
        let local = cameraToWorld.inverse * SIMD4<Float>(point, 1)
        let depth = -local.z
        guard depth > 0.01, depth.isFinite else { return nil }
        let x = local.x / depth / (tanHalf * aspect)
        let y = local.y / depth / tanHalf
        return SIMD2((x + 1) / 2 * viewportSize.x, (1 - y) / 2 * viewportSize.y)
    }

    public func ray(through screenPoint: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard isUsable, screenPoint.x.isFinite, screenPoint.y.isFinite else { return nil }
        let x = (screenPoint.x / viewportSize.x * 2 - 1) * tanHalf * aspect
        let y = (1 - screenPoint.y / viewportSize.y * 2) * tanHalf
        let local = SIMD4<Float>(x, y, -1, 0)
        let world = cameraToWorld * local
        return (position, simd_normalize(SIMD3(world.x, world.y, world.z)))
    }
}

public enum RayPlane {
    /// Where the ray meets the plane in front of its origin, nil when it runs along the plane or away from it.
    public static func intersection(origin: SIMD3<Float>, direction: SIMD3<Float>, planePoint: SIMD3<Float>, planeNormal: SIMD3<Float>) -> SIMD3<Float>? {
        let denominator = simd_dot(direction, planeNormal)
        guard abs(denominator) > 1e-6 else { return nil }
        let distance = simd_dot(planePoint - origin, planeNormal) / denominator
        guard distance > 0, distance.isFinite else { return nil }
        return origin + direction * distance
    }
}
