import Foundation
import simd

/// Frames the 3D review camera for the real viewport, and maps between world points and the
/// viewport. Built on `OrbitCamera`: the angles and target come from its `framing` and `topView`,
/// only the distance is chosen here, from the bounds, the viewport aspect ratio, and the field of view.
///
/// Normalized viewport coordinates: x to the right, y up, -1 and 1 at the edges (a pinhole camera
/// looking down its local -Z, as `OrbitCamera.transformMatrix` defines it).
public enum ReviewCameraFraming {
    /// The room fills this fraction of the smaller side of the view, leaving a margin for labels.
    public static let fillFraction: Float = 0.8
    /// A single sampler has zero-size bounds; this keeps a small room-sized view around it.
    public static let minimumHalfExtentMeters: Float = 0.5
    public static let defaultCamera = OrbitCamera(target: SIMD3<Float>(0, 1, 0), distance: 8, azimuthRadians: .pi / 4, elevationRadians: .pi / 6)

    private static let nearDepth: Float = 0.01
    private static let fallbackAspect: Float = 1
    private static let fallbackVerticalFOV: Float = 50 * .pi / 180

    /// `fitting` are the points that must fill the view, for example the corners of the walls
    /// (`ReviewSceneBounds.framingPoints`). A room turned against the world axes then fills the
    /// view itself, instead of the larger box around it. Empty: the corners of the bounds.
    public static func camera(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>, fitting points: [SIMD3<Float>] = [], viewportAspect: Float, verticalFOVRadians: Float, topView: Bool) -> OrbitCamera {
        let values = [boundsMin.x, boundsMin.y, boundsMin.z, boundsMax.x, boundsMax.y, boundsMax.z]
        guard values.allSatisfy(\.isFinite), boundsMin.x <= boundsMax.x, boundsMin.y <= boundsMax.y, boundsMin.z <= boundsMax.z else {
            return defaultCamera
        }
        let aspect = validAspect(viewportAspect)
        let fov = validFOV(verticalFOVRadians)
        let center = (boundsMin + boundsMax) / 2
        let half = simd_max((boundsMax - boundsMin) / 2, SIMD3<Float>(repeating: minimumHalfExtentMeters))
        let finitePoints = points.filter(SpatialMath.isFinite)
        let corners = finitePoints.isEmpty ? boxCorners(min: center - half, max: center + half) : finitePoints

        var camera = topView ? OrbitCamera.topView(boundsMin: boundsMin, boundsMax: boundsMax) : OrbitCamera.framing(boundsMin: boundsMin, boundsMax: boundsMax)
        // Moving the camera back along its fixed view direction only shrinks every projected
        // coordinate, so the extent is monotonic in distance and a bisection finds the fit.
        // Searching the range `OrbitCamera.zoom` allows means the framed view is one the user can also zoom back to.
        var low = OrbitCamera.distanceRangeMeters.lowerBound
        var high = OrbitCamera.distanceRangeMeters.upperBound
        for _ in 0..<40 {
            let mid = (low + high) / 2
            camera.distance = mid
            if extent(of: corners, camera: camera, aspect: aspect, fov: fov) > fillFraction {
                low = mid
            } else {
                high = mid
            }
        }
        camera.distance = high
        return camera
    }

    /// Nil when the point is at or behind the camera.
    public static func project(_ point: SIMD3<Float>, camera: OrbitCamera, viewportAspect: Float, verticalFOVRadians: Float) -> SIMD2<Float>? {
        let local = camera.transformMatrix.inverse * SIMD4<Float>(point, 1)
        let depth = -local.z
        guard depth > nearDepth else { return nil }
        let tanHalf = tan(validFOV(verticalFOVRadians) / 2)
        return SIMD2<Float>(local.x / depth / (tanHalf * validAspect(viewportAspect)), local.y / depth / tanHalf)
    }

    /// The world-space ray from the camera through a normalized viewport point, for hit testing taps.
    public static func ray(throughNormalized point: SIMD2<Float>, camera: OrbitCamera, viewportAspect: Float, verticalFOVRadians: Float) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let tanHalf = tan(validFOV(verticalFOVRadians) / 2)
        let localDirection = SIMD4<Float>(point.x * tanHalf * validAspect(viewportAspect), point.y * tanHalf, -1, 0)
        let world = camera.transformMatrix * localDirection
        return (camera.position, simd_normalize(SIMD3<Float>(world.x, world.y, world.z)))
    }

    private static func extent(of corners: [SIMD3<Float>], camera: OrbitCamera, aspect: Float, fov: Float) -> Float {
        var largest: Float = 0
        for corner in corners {
            guard let point = project(corner, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov) else { return .infinity }
            largest = max(largest, abs(point.x), abs(point.y))
        }
        return largest
    }

    private static func boxCorners(min minB: SIMD3<Float>, max maxB: SIMD3<Float>) -> [SIMD3<Float>] {
        var corners: [SIMD3<Float>] = []
        for x in [minB.x, maxB.x] {
            for y in [minB.y, maxB.y] {
                for z in [minB.z, maxB.z] {
                    corners.append(SIMD3<Float>(x, y, z))
                }
            }
        }
        return corners
    }

    private static func validAspect(_ aspect: Float) -> Float {
        aspect.isFinite && aspect > 0 ? aspect : fallbackAspect
    }

    private static func validFOV(_ fov: Float) -> Float {
        fov.isFinite && fov > 0 && fov < .pi ? fov : fallbackVerticalFOV
    }
}
