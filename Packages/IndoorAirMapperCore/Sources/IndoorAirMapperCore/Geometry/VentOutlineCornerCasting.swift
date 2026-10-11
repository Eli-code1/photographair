import simd

/// Review A, I2: the corners Vision found in the image of one frame are cast along the rays of
/// the camera of THAT frame. Vision runs behind an await, and the newest frame is then a later
/// one: its pose cast the image points of another pose (at 30 degrees a second and 50 ms, about
/// 7 cm at a ceiling 2.7 m away), and the outline came out larger, smaller, or shifted.
public enum VentOutlineCornerCasting {
    /// `imagePoints` are normalized points of the captured image (top left, top right, bottom
    /// right, bottom left). `cast` raycasts one ray into the room, nil on a miss. One corner that
    /// misses is put on the plane of the other three (`VentOutlineCornerCompletion`); two that
    /// miss, or a camera that gives no ray, drop the rectangle.
    public static func corners(
        imagePoints: [SIMD2<Float>],
        camera: CapturedCamera,
        tap: SIMD3<Float>,
        cast: (_ origin: SIMD3<Float>, _ direction: SIMD3<Float>) -> SIMD3<Float>?
    ) -> (corners: [SIMD3<Float>], completedOne: Bool)? {
        guard imagePoints.count == 4 else { return nil }
        var hits: [SIMD3<Float>?] = []
        for point in imagePoints {
            guard let ray = camera.ray(throughNormalizedImagePoint: point) else { return nil }
            hits.append(cast(ray.origin, ray.direction))
        }
        guard let corners = VentOutlineCornerCompletion.corners(hits: hits, imagePoints: imagePoints, camera: camera, tap: tap) else { return nil }
        return (corners, hits.contains { $0 == nil })
    }
}
