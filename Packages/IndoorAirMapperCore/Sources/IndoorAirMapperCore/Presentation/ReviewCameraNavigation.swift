import Foundation
import simd

/// How fingers move the 3D review camera, so the room stays under them (task 151, from the owner on an iPhone 13
/// mini: "if I had wanted to navigate around using my fingers, it is possible to zoom in properly").
///
/// - A pinch zooms toward the spot between the fingers, as Maps and Photos do. It used to zoom toward the middle of
///   the room, so on a small screen a corner could not be brought closer without first dragging it to the middle.
/// - The spot under the fingers when two fingers touch down stays under them through the pinch and the drag, on any
///   screen size (zoomed toward, and moved at its own depth).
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
    ///
    /// With `home` (the view that shows the whole room), pinching out also brings the room back to the middle, a
    /// little at each step, so it is centered again just as the whole room fits; out about the fingers alone, the room
    /// ended small at one edge. Past `home`'s distance a pinch out keeps the view's middle where it is.
    public static func zoomed(_ camera: OrbitCamera, scale: Float, about focus: SIMD3<Float>, home: OrbitCamera?) -> OrbitCamera {
        guard let home, scale.isFinite, scale > 1, SpatialMath.isFinite(home.target), home.distance > 0 else {
            return zoomed(camera, scale: scale, about: focus)
        }
        guard camera.distance < home.distance else {
            var out = camera
            out.zoom(scale: scale)
            return out
        }
        var result = zoomed(camera, scale: scale, about: focus)
        let left = (home.distance - result.distance) / (home.distance - camera.distance)
        result.target = home.target + (result.target - home.target) * min(max(left, 0), 1)
        return result
    }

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

    /// A spot closer to the camera than this along its view moves the room as its middle does.
    static let minimumGrabDepthMeters: Float = 0.3

    /// A two-finger drag of `points` (x right, y down, as UIKit gives them) that keeps `grabbed`, the spot the fingers
    /// took hold of, under the fingers: the room moves at that spot's depth, so a sampler near the camera keeps pace
    /// with them instead of running ahead. In the top view every depth moves alike. A spot the camera can't see moves
    /// the room at its middle's depth.
    public static func panned(_ camera: OrbitCamera, byPoints points: SIMD2<Float>, grabbing grabbed: SIMD3<Float>, viewportHeightPoints: Float, verticalFOVRadians: Float, projection: ReviewProjection) -> OrbitCamera {
        guard viewportHeightPoints > 0, points.x.isFinite, points.y.isFinite, camera.distance > 0 else { return camera }
        let forward = simd_normalize(camera.target - camera.position)
        var depth = camera.distance
        if SpatialMath.isFinite(grabbed) {
            let along = simd_dot(grabbed - camera.position, forward)
            if along.isFinite, along > minimumGrabDepthMeters { depth = along }
        }
        let meters = ReviewCameraFraming.metersPerPoint(atDistance: depth, camera: camera, viewportHeightPoints: viewportHeightPoints, verticalFOVRadians: verticalFOVRadians, projection: projection)
        guard meters.isFinite, meters > 0 else { return camera }
        var result = camera
        result.pan(deltaRight: -points.x * meters, deltaUp: points.y * meters)
        return result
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
