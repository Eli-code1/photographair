import Foundation
import simd

/// Dragging the ghost over a surface in the 3D review (task 45). A finger that goes down on the
/// ghost, or near enough for a thumb, moves it instead of turning the view. The ghost lands where
/// the finger's ray meets the surface, so it stays under the finger however far away the surface is.
public enum PlacementDrag {
    /// Apple's smallest comfortable touch target: a ghost smaller than that on screen is still grabbed.
    public static let grabRadiusPoints: Float = 44

    public struct Grab: Equatable, Sendable {
        /// From the finger to the ghost's point on the surface, in points, kept for the whole drag.
        public var offset: SIMD2<Float>
        /// Nil: the ghost stands on something no choice names (the side of a box), and the drag
        /// lands on what the ray hits.
        public var surface: PlacementSurface?

        /// The screen point, in points, whose ray the ghost follows.
        public func aimPoint(finger: SIMD2<Float>) -> SIMD2<Float> { finger + offset }
    }

    /// Screen points (x right, y down). The ghost runs on screen from the point on the surface to
    /// the marker's point (a sampler's intake, above it); a finger within reach of any part of
    /// that grabs it. What was grabbed stays under the finger: the surface point keeps its offset.
    /// Nil when the ghost is not on screen or the finger is too far.
    public static func grab(touch: SIMD2<Float>, ghostOnScreen: SIMD2<Float>?, surfaceOnScreen: SIMD2<Float>?, surface: PlacementSurface?) -> Grab? {
        guard let base = surfaceOnScreen ?? ghostOnScreen, touch.x.isFinite, touch.y.isFinite else { return nil }
        let top = ghostOnScreen ?? base
        guard distance(from: touch, toSegment: (base, top)) <= grabRadiusPoints else { return nil }
        return Grab(offset: base - touch, surface: surface)
    }

    private static func distance(from point: SIMD2<Float>, toSegment segment: (SIMD2<Float>, SIMD2<Float>)) -> Float {
        let along = segment.1 - segment.0
        let length = simd_length_squared(along)
        guard length > 1e-6 else { return simd_distance(point, segment.0) }
        let share = min(1, max(0, simd_dot(point - segment.0, along) / length))
        return simd_distance(point, segment.0 + along * share)
    }

    /// The chosen surface, or the one the ghost stands on when nothing is chosen.
    public static func surface(chosen: PlacementSurface?, ghostOn target: RoomModelHitTarget) -> PlacementSurface? {
        chosen ?? PlacementSurfaceChoice.surface(of: target)
    }

    public static func target(ray: (origin: SIMD3<Float>, direction: SIMD3<Float>), surface: PlacementSurface?, geometry: RoomGeometry, isPlanView: Bool, wallHeight: Float?, tops: DrawnFurnitureTops = DrawnFurnitureTops()) -> PlacementTargetResult {
        PlacementTargeting.target(origin: ray.origin, direction: ray.direction, surface: surface, geometry: geometry, isPlanView: isPlanView, wallHeight: wallHeight, tops: tops)
    }
}
