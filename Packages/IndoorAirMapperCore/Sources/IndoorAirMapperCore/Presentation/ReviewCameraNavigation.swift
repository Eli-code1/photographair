import Foundation
import simd

/// How fingers move the 3D review camera, so the room stays under them (task 151, from the owner on an iPhone 13
/// mini: "if I had wanted to navigate around using my fingers, it is possible to zoom in properly").
///
/// - A pinch zooms toward the spot between the fingers, as Maps and Photos do. It used to zoom toward the middle of
///   the room, so on a small screen a corner could not be brought closer without first dragging it to the middle.
/// - A two-finger drag moves the room exactly as far as the fingers move, on any screen size.
/// - The point the camera turns around stays within a meter of the room, so the room can't be dragged out of sight.
public enum ReviewCameraNavigation {
    /// How far past the room's box the camera's center may go.
    public static let targetMarginMeters: Float = 1

    /// A sampler or vent drawn within this many points of the fingers is what a pinch zooms toward. They aren't part of
    /// the room model, so without this a pinch over a sampler on a tripod zoomed toward the wall behind it.
    public static let markerPickRadiusPoints: Float = 60
    /// A pinch never brings the camera closer than this to the spot it zooms toward, so one big pinch can't press the
    /// view against a wall or a table top.
    public static let minimumFocusDistanceMeters: Float = 1

    /// The point under a viewport point: the nearest sampler or vent drawn within `markerPickRadiusPoints`, else what
    /// the room model shows there, else the point at the camera target's depth, so a pinch over empty space still
    /// zooms toward the fingers.
    public static func focusPoint(normalized: SIMD2<Float>, camera: OrbitCamera, viewportAspect: Float, verticalFOVRadians: Float, projection: ReviewProjection, geometry: RoomGeometry?, markers: [SIMD3<Float>] = [], viewportHeightPoints: Float = 0) -> SIMD3<Float> {
        if viewportHeightPoints > 0 {
            var nearest: (point: SIMD3<Float>, points: Float)?
            for marker in markers where SpatialMath.isFinite(marker) {
                guard let onScreen = ReviewCameraFraming.project(marker, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: verticalFOVRadians, projection: projection) else { continue }
                let offset = (onScreen - normalized) / 2 * SIMD2<Float>(viewportHeightPoints * viewportAspect, viewportHeightPoints)
                let points = simd_length(offset)
                if points <= markerPickRadiusPoints, points < (nearest?.points ?? .infinity) { nearest = (marker, points) }
            }
            if let nearest { return nearest.point }
        }
        let ray = ReviewCameraFraming.ray(throughNormalized: normalized, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: verticalFOVRadians, projection: projection)
        if let geometry, let hit = RoomModelRaycaster.raycast(origin: ray.origin, direction: ray.direction, in: geometry) {
            return hit.position
        }
        let forward = simd_normalize(camera.target - camera.position)
        let along = simd_dot(ray.direction, forward)
        guard along > 1e-4 else { return camera.target }
        let distance = simd_dot(camera.target - ray.origin, forward) / along
        let point = ray.origin + ray.direction * distance
        return SpatialMath.isFinite(point) ? point : camera.target
    }

    /// A zoom by `scale` (below 1 comes closer) that keeps `focus` where it is on screen: the camera and its target
    /// move toward (or away from) the focus together. Within `OrbitCamera.distanceRangeMeters`, as `zoom` is, and
    /// never closer to the focus than `minimumFocusDistanceMeters`.
    public static func zoomed(_ camera: OrbitCamera, scale: Float, about focus: SIMD3<Float>) -> OrbitCamera {
        guard scale.isFinite, scale > 0, SpatialMath.isFinite(focus), camera.distance > 0 else { return camera }
        var scale = scale
        let fromFocus = simd_distance(camera.position, focus)
        if scale < 1, fromFocus * scale < minimumFocusDistanceMeters {
            scale = min(1, minimumFocusDistanceMeters / max(fromFocus, 1e-6))
        }
        var result = camera
        result.zoom(scale: scale)
        let applied = result.distance / camera.distance
        result.target = focus + (camera.target - focus) * applied
        return result
    }

    /// Meters the target moves per point of two-finger travel, so the room at the target's depth follows the fingers.
    public static func metersPerPoint(camera: OrbitCamera, viewportHeightPoints: Float, verticalFOVRadians: Float) -> Float {
        ReviewCameraFraming.metersPerPoint(atDistance: camera.distance, camera: camera, viewportHeightPoints: viewportHeightPoints, verticalFOVRadians: verticalFOVRadians, projection: .orthographic)
    }

    /// The camera with its target kept within `targetMarginMeters` of the box; nil bounds leave it as it is.
    public static func keptNearRoom(_ camera: OrbitCamera, boundsMin: SIMD3<Float>?, boundsMax: SIMD3<Float>?) -> OrbitCamera {
        guard let boundsMin, let boundsMax, SpatialMath.isFinite(boundsMin), SpatialMath.isFinite(boundsMax) else { return camera }
        let margin = SIMD3<Float>(repeating: targetMarginMeters)
        var result = camera
        result.target = simd_clamp(camera.target, boundsMin - margin, boundsMax + margin)
        return result
    }
}
