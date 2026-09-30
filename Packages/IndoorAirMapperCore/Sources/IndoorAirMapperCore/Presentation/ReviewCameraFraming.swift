import Foundation
import simd

/// How the review camera draws. "Top" draws without perspective (task 45), so walls do not lean
/// and the ceiling lies exactly on the floor plan. The orthographic view shows the plane through
/// the camera target at the same size the perspective camera shows it, so zoom and pan feel alike.
public enum ReviewProjection: Equatable, Sendable {
    case perspective, orthographic
}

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
    public static func camera(boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>, fitting points: [SIMD3<Float>] = [], viewportAspect: Float, verticalFOVRadians: Float, topView: Bool, projection: ReviewProjection = .perspective) -> OrbitCamera {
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
            if extent(of: corners, camera: camera, aspect: aspect, fov: fov, projection: projection) > fillFraction {
                low = mid
            } else {
                high = mid
            }
        }
        camera.distance = high
        return camera
    }

    /// Nil when the point is at or behind the camera.
    public static func project(_ point: SIMD3<Float>, camera: OrbitCamera, viewportAspect: Float, verticalFOVRadians: Float, projection: ReviewProjection = .perspective) -> SIMD2<Float>? {
        let local = camera.transformMatrix.inverse * SIMD4<Float>(point, 1)
        let depth = -local.z
        let tanHalf = tan(validFOV(verticalFOVRadians) / 2)
        let aspect = validAspect(viewportAspect)
        switch projection {
        case .perspective:
            guard depth > nearDepth else { return nil }
            return SIMD2<Float>(local.x / depth / (tanHalf * aspect), local.y / depth / tanHalf)
        case .orthographic:
            guard depth > nearDepth - orthographicBackoffMeters else { return nil }
            let halfHeight = orthographicHalfHeight(camera: camera, tanHalf: tanHalf)
            return SIMD2<Float>(local.x / (halfHeight * aspect), local.y / halfHeight)
        }
    }

    /// Without perspective the camera's distance only sets the size of the view. The camera itself
    /// stands this far further back, so zooming in never puts it inside the room below the ceiling.
    public static let orthographicBackoffMeters: Float = 50

    /// Where the orthographic render camera stands: behind `camera.position` along its view.
    public static func orthographicCameraPosition(camera: OrbitCamera) -> SIMD3<Float> {
        camera.position - forward(of: camera) * orthographicBackoffMeters
    }

    private static func forward(of camera: OrbitCamera) -> SIMD3<Float> {
        let column = camera.transformMatrix.columns.2
        return -simd_normalize(SIMD3<Float>(column.x, column.y, column.z))
    }

    /// The world-space ray from the camera through a normalized viewport point, for hit testing
    /// taps. Without perspective every ray runs along the view direction from its own point on the
    /// camera's plane.
    public static func ray(throughNormalized point: SIMD2<Float>, camera: OrbitCamera, viewportAspect: Float, verticalFOVRadians: Float, projection: ReviewProjection = .perspective) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let tanHalf = tan(validFOV(verticalFOVRadians) / 2)
        let aspect = validAspect(viewportAspect)
        let matrix = camera.transformMatrix
        switch projection {
        case .perspective:
            let localDirection = SIMD4<Float>(point.x * tanHalf * aspect, point.y * tanHalf, -1, 0)
            let world = matrix * localDirection
            return (camera.position, simd_normalize(SIMD3<Float>(world.x, world.y, world.z)))
        case .orthographic:
            let halfHeight = orthographicHalfHeight(camera: camera, tanHalf: tanHalf)
            let onPlane = matrix * SIMD4<Float>(point.x * halfHeight * aspect, point.y * halfHeight, 0, 1)
            let direction = forward(of: camera)
            return (SIMD3<Float>(onPlane.x, onPlane.y, onPlane.z) - direction * orthographicBackoffMeters, direction)
        }
    }

    /// The `scale` of RealityKit's orthographic camera: half the height of the view in meters.
    /// Measured in the simulator (task 45): the full height drew the plan at half the size.
    public static func orthographicScale(camera: OrbitCamera, verticalFOVRadians: Float) -> Float {
        orthographicHalfHeight(camera: camera, tanHalf: tan(validFOV(verticalFOVRadians) / 2))
    }

    /// Meters of the world per point of the view at `distance` from the camera: the same at every
    /// distance without perspective.
    public static func metersPerPoint(atDistance distance: Float, camera: OrbitCamera, viewportHeightPoints: Float, verticalFOVRadians: Float, projection: ReviewProjection) -> Float {
        guard viewportHeightPoints > 0 else { return 0 }
        let depth = projection == .orthographic ? camera.distance : distance
        return 2 * depth * tan(validFOV(verticalFOVRadians) / 2) / viewportHeightPoints
    }

    private static func orthographicHalfHeight(camera: OrbitCamera, tanHalf: Float) -> Float {
        max(camera.distance * tanHalf, 1e-3)
    }

    private static func extent(of corners: [SIMD3<Float>], camera: OrbitCamera, aspect: Float, fov: Float, projection: ReviewProjection) -> Float {
        var largest: Float = 0
        for corner in corners {
            guard let point = project(corner, camera: camera, viewportAspect: aspect, verticalFOVRadians: fov, projection: projection) else { return .infinity }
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
