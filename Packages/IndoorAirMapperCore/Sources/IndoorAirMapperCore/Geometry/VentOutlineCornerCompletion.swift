import CoreGraphics
import Foundation
import simd

/// The camera of one captured picture, as ARKit hands it over: its pose and its pinhole
/// intrinsics in pixels of the captured image. The captured image is in the sensor's own
/// orientation, and so are the normalized image points ((0,0) top left, (1,1) bottom right) that
/// Vision's corners are turned into. The camera looks along its local -Z with +Y up, as ARKit's.
public struct CapturedCamera: Equatable, Sendable {
    public var cameraToWorld: simd_float4x4
    /// Column major as `ARCamera.intrinsics`: focal lengths on the diagonal, the principal point in the third column.
    public var intrinsics: simd_float3x3
    public var imageResolution: SIMD2<Float>

    public init(cameraToWorld: simd_float4x4, intrinsics: simd_float3x3, imageResolution: SIMD2<Float>) {
        self.cameraToWorld = cameraToWorld
        self.intrinsics = intrinsics
        self.imageResolution = imageResolution
    }

    public var position: SIMD3<Float> {
        SIMD3(cameraToWorld.columns.3.x, cameraToWorld.columns.3.y, cameraToWorld.columns.3.z)
    }

    private var focal: SIMD2<Float> { SIMD2(intrinsics.columns.0.x, intrinsics.columns.1.y) }
    private var principal: SIMD2<Float> { SIMD2(intrinsics.columns.2.x, intrinsics.columns.2.y) }

    private var isUsable: Bool {
        focal.x.isFinite && focal.y.isFinite && focal.x > 1 && focal.y > 1
            && imageResolution.x > 0 && imageResolution.y > 0 && principal.x.isFinite && principal.y.isFinite
    }

    /// The ray from the camera through a normalized point of the captured image.
    public func ray(throughNormalizedImagePoint point: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard isUsable, point.x.isFinite, point.y.isFinite else { return nil }
        let pixel = point * imageResolution
        // Image y runs down, camera y up.
        let local = SIMD4<Float>((pixel.x - principal.x) / focal.x, -(pixel.y - principal.y) / focal.y, -1, 0)
        let world = cameraToWorld * local
        return (position, simd_normalize(SIMD3(world.x, world.y, world.z)))
    }

    /// Where a point of the room is in the captured image, nil behind the camera.
    public func normalizedImagePoint(of point: SIMD3<Float>) -> SIMD2<Float>? {
        guard isUsable else { return nil }
        let local = cameraToWorld.inverse * SIMD4<Float>(point, 1)
        let depth = -local.z
        guard depth > 0.01, depth.isFinite else { return nil }
        let pixel = SIMD2<Float>(local.x / depth * focal.x + principal.x, -local.y / depth * focal.y + principal.y)
        return pixel / imageResolution
    }
}

/// Task 47: a slanted vent far up in a ceiling often has one corner whose raycast misses (the
/// corner lies where ARKit has no surface yet). Such a rectangle was dropped. Now the missing
/// corner is put where the camera ray through Vision's corner meets the plane of the other three.
public enum VentOutlineCornerCompletion {
    /// `hits` and `imagePoints` in the order of the corners (top left, top right, bottom right,
    /// bottom left). Four hits are kept as they are. With one missing, the three must span the
    /// surface that was tapped: the tap lies within `maximumPlaneDeviationMeters` of their plane,
    /// so three corners on a ceiling and a wall are not joined into a made-up rectangle. Two or
    /// more missing: nil.
    public static func corners(hits: [SIMD3<Float>?], imagePoints: [SIMD2<Float>], camera: CapturedCamera, tap: SIMD3<Float>) -> [SIMD3<Float>]? {
        guard hits.count == 4, imagePoints.count == 4 else { return nil }
        let found = hits.compactMap { $0 }
        if found.count == 4 { return found }
        guard found.count == 3, let missing = hits.firstIndex(where: { $0 == nil }),
              (found + [tap]).allSatisfy(SpatialMath.isFinite) else { return nil }
        let cross = simd_cross(found[1] - found[0], found[2] - found[0])
        let length = simd_length(cross)
        guard length > 1e-6 else { return nil }
        let normal = cross / length
        guard abs(simd_dot(tap - found[0], normal)) <= VentOutlineConstants.maximumPlaneDeviationMeters,
              let ray = camera.ray(throughNormalizedImagePoint: imagePoints[missing]),
              let corner = RayPlane.intersection(origin: ray.origin, direction: ray.direction, planePoint: found[0], planeNormal: normal)
        else { return nil }
        var corners = hits
        corners[missing] = corner
        return corners.compactMap { $0 }
    }
}

/// Task 47: which of the rectangles Vision found in the region are looked at.
public enum VentOutlineSearch {
    /// The ones nearest to the middle of the picture first, where the reticle is: a small vent
    /// at the reticle comes before a big shape at the edge of the region.
    public static func nearestToMiddle(_ rectangles: [HVACImageCandidate], limit: Int = VentOutlineConstants.searchMaximumRectangles) -> [HVACImageCandidate] {
        func distance(_ rectangle: HVACImageCandidate) -> CGFloat {
            let x = (rectangle.topLeft.x + rectangle.topRight.x + rectangle.bottomRight.x + rectangle.bottomLeft.x) / 4 - 0.5
            let y = (rectangle.topLeft.y + rectangle.topRight.y + rectangle.bottomRight.y + rectangle.bottomLeft.y) / 4 - 0.5
            return (x * x + y * y).squareRoot()
        }
        return Array(rectangles.enumerated()
            .sorted { first, second in
                let a = distance(first.element), b = distance(second.element)
                return a != b ? a < b : first.offset < second.offset
            }
            .prefix(max(limit, 0))
            .map(\.element))
    }
}
