import CoreGraphics
import Foundation
import simd

/// Task 65 (review C, finding 1): a box of the trained detector laid on the surface it is on.
///
/// The detector gives an upright box around the vent in the picture, not the vent's corners. The
/// four corners raycast one by one, as for a rectangle, landed far away for a vent turned in the
/// picture and seen at a slant: on the floor beyond a floor register (0.17 by 0.29 m saved as
/// 0.97 by 1.18 m), on the ceiling above a high grille. Here only the box's center is raycast; the
/// four corners are laid on the plane of that hit (its point and normal), along the picture's right
/// and up as they lie in that plane; bug hunt 5: the sides are where the rays through the middles
/// of the box's edges meet that plane. No corner can reach another surface. When a rectangle of the rectangle search lies inside the box, its corners are
/// used instead (`ImageCornerConversion.tightened`).
public enum HVACDetectorBoxPlacement {
    /// A hit nearer the camera than this is not a surface the detector saw.
    public static let minimumDepthMeters: Float = 0.05

    /// Top left, top right, bottom right, bottom left in the room, on the plane through `centerHit`
    /// with `surfaceNormal`. Without a usable normal the plane faces the camera. Nil when the hit is
    /// behind or at the camera, the camera has no usable focal lengths, or the box has no size.
    public static func corners(ofBox box: HVACImageCandidate, centerHit: SIMD3<Float>, surfaceNormal: SIMD3<Float>?, camera: CapturedCamera) -> [SIMD3<Float>]? {
        let focal = SIMD2<Float>(camera.intrinsics.columns.0.x, camera.intrinsics.columns.1.y)
        guard focal.x.isFinite, focal.y.isFinite, focal.x > 1, focal.y > 1,
              camera.imageResolution.x > 0, camera.imageResolution.y > 0, isFinite(centerHit) else { return nil }
        let local = camera.cameraToWorld.inverse * SIMD4<Float>(centerHit, 1)
        let depth = -local.z
        guard depth.isFinite, depth > minimumDepthMeters else { return nil }

        let extent = ImageCornerConversion.boundingBox(of: box).map { Float($0) }
        guard extent.count == 4, extent.allSatisfy(\.isFinite), extent[2] > 0, extent[3] > 0 else { return nil }

        let cameraPosition = camera.position
        let right = simd_normalize(SIMD3(camera.cameraToWorld.columns.0.x, camera.cameraToWorld.columns.0.y, camera.cameraToWorld.columns.0.z))
        let up = simd_normalize(SIMD3(camera.cameraToWorld.columns.1.x, camera.cameraToWorld.columns.1.y, camera.cameraToWorld.columns.1.z))
        var normal = cameraPosition - centerHit
        if let surfaceNormal, isFinite(surfaceNormal), simd_length(surfaceNormal) > 1e-4 {
            normal = surfaceNormal
        }
        guard simd_length(normal) > 1e-6 else { return nil }
        normal = simd_normalize(normal)
        // Toward the camera, the side the vent was seen from.
        if simd_dot(normal, cameraPosition - centerHit) < 0 { normal = -normal }

        // The picture's right laid into the plane; for a plane that holds no part of it, the up.
        var widthAxis = right - simd_dot(right, normal) * normal
        if simd_length(widthAxis) < 1e-3 { widthAxis = simd_cross(up, normal) }
        guard simd_length(widthAxis) > 1e-6 else { return nil }
        widthAxis = simd_normalize(widthAxis)
        var heightAxis = simd_normalize(simd_cross(normal, widthAxis))
        // The picture's up, so the corners keep their names.
        if simd_dot(heightAxis, up) < 0 { heightAxis = -heightAxis }

        // Bug hunt 5: the sides are where the camera rays through the middles of the box's four edges meet the plane,
        // not the box's size at the center's depth, which is the size of a thing facing the camera: a floor register
        // or a ceiling slot seen at a slant was too short front to back. A view more than `steepestViewAngleDegrees`
        // (75) from the plane's facing is refused, as a missed hit is.
        let middleX = extent[0] + extent[2] / 2, middleY = extent[1] + extent[3] / 2
        let edgeMiddles = [SIMD2(extent[0], middleY), SIMD2(extent[0] + extent[2], middleY), SIMD2(middleX, extent[1]), SIMD2(middleX, extent[1] + extent[3])]
        let notGrazing = cos(DepthSampling.steepestViewAngleDegrees * .pi / 180)
        var hits: [SIMD3<Float>] = []
        for point in edgeMiddles {
            guard let ray = camera.ray(throughNormalizedImagePoint: point), abs(simd_dot(ray.direction, normal)) >= notGrazing,
                  let hit = RayPlane.intersection(origin: ray.origin, direction: ray.direction, planePoint: centerHit, planeNormal: normal) else { return nil }
            hits.append(hit)
        }
        let width = abs(simd_dot(hits[1] - hits[0], widthAxis))
        let height = abs(simd_dot(hits[2] - hits[3], heightAxis))
        guard width.isFinite, height.isFinite, width > 1e-4, height > 1e-4 else { return nil }

        let halfWidth = widthAxis * width / 2
        let halfHeight = heightAxis * height / 2
        return [
            centerHit - halfWidth + halfHeight,
            centerHit + halfWidth + halfHeight,
            centerHit + halfWidth - halfHeight,
            centerHit - halfWidth - halfHeight,
        ]
    }

    /// The observation of the box laid on its plane, with the source, shape, and confidence of the
    /// box, and `boxSource` `detectorPlane`.
    public static func observation(
        ofBox box: HVACImageCandidate,
        centerHit: SIMD3<Float>,
        surfaceNormal: SIMD3<Float>?,
        camera: CapturedCamera,
        timestamp: TimeInterval
    ) -> HVACWorldObservation? {
        guard let corners = corners(ofBox: box, centerHit: centerHit, surfaceNormal: surfaceNormal, camera: camera) else { return nil }
        var observation = WorldRectangleEstimator.estimate(
            corners: corners, cameraPosition: camera.position, visionConfidence: box.visionConfidence,
            grilleScore: box.grilleScore, timestamp: timestamp
        )
        observation?.source = box.source
        observation?.shape = box.shape
        observation?.boxSource = .detectorPlane
        return observation
    }

    private static func isFinite(_ vector: SIMD3<Float>) -> Bool {
        vector.x.isFinite && vector.y.isFinite && vector.z.isFinite
    }
}
