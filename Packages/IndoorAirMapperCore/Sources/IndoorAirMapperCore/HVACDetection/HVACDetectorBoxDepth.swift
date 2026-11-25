import Foundation
import simd

/// Task 87: the plane the depth inside a box of the vent model shows, the box's measured facing.
public struct HVACBoxDepthPlane: Equatable, Sendable {
    /// The mean of the points the plane was fitted to; the plane passes through it.
    public var point: SIMD3<Float>
    /// Unit, toward the camera.
    public var normal: SIMD3<Float>
    public var rmsResidualMeters: Float
    public var pointCount: Int
}

/// Task 87 (the owner's corner register of build 96: a box of the vent model, placed on its single center hit, which
/// landed on the floor's plane, so its slanted face was saved flat on the floor). A box of the vent model is an upright
/// box around the vent, not its corners, so it never had a facing measured as a plane, and task b115's slant could not
/// apply. Here the depth of the frame (the LiDAR's) is read at a grid of points in the middle of the box, the points
/// are placed in the room with the frame's intrinsics and camera, and a plane is fitted to them
/// (`PlaneFitting.leastSquares`). The fit counts only when it passes every check:
///
/// | Check | Number |
/// |---|---|
/// | Only the middle of the box is read: its edges hold the wall, the floor or the frame around the vent, and a long vent turned in the picture leaves the corners of its upright box | the middle third of each side (`innerShare`), `gridSide` by `gridSide` (7 by 7) points; the middle third of a box tight around a vent 2.5 times as long as high stays on it turned up to 26 degrees, half of it only up to 11 |
/// | Enough depth of high confidence, in the LiDAR's range | at least `minimumPoints` (16) different depth pixels, 4 by 4; `DepthSampling`'s confidence and range |
/// | Spread over the box, not bunched in one part | a point in each quarter of the middle |
/// | Flat: the points lie on the plane | their distances' root mean square at most `maximumResidualMeters` (1 cm, the depth's noise) |
/// | One face: the top and the bottom half, and the left and the right half, read the same facing | each within b111's 15 degrees (`meaningfulLeanDegrees`) of the whole |
/// | Seen, not edge on | within `DepthSampling.steepestViewAngleDegrees` (75) of facing the camera |
///
/// So clutter in front of the grille (it stands off the face) and a box on the bare corner of a wall and the floor (its
/// halves read the wall and the floor) give no facing, and the box is placed on its center hit as before.
public enum HVACDetectorBoxDepth {
    public static let innerShare: Float = 1.0 / 3
    public static let gridSide = 7
    public static let minimumPoints = 16
    public static let maximumResidualMeters: Float = 0.01

    private struct Sample {
        var row: Int
        var column: Int
        var point: SIMD3<Float>
    }

    /// Nil when a check fails (see the type), the camera is not usable, or the box has no size.
    public static func plane(ofBox box: HVACImageCandidate, depth: DepthImage, camera: CapturedCamera) -> HVACBoxDepthPlane? {
        let samples = samples(ofBox: box, depth: depth, camera: camera)
        guard samples.count >= minimumPoints else { return nil }
        let middle = gridSide / 2
        let quarters = [(true, true), (true, false), (false, true), (false, false)]
        guard quarters.allSatisfy({ top, left in
            samples.contains { ($0.row < middle) == top && $0.row != middle && ($0.column < middle) == left && $0.column != middle }
        }) else { return nil }
        guard let whole = PlaneFitting.leastSquares(samples.map(\.point)), whole.rmsResidualMeters <= maximumResidualMeters else { return nil }

        let sameFacing = cos(VentSurfaceSnapConstants.meaningfulLeanDegrees * .pi / 180)
        let halves: [(Sample) -> Bool] = [{ $0.row < middle }, { $0.row > middle }, { $0.column < middle }, { $0.column > middle }]
        for half in halves {
            guard let fit = PlaneFitting.leastSquares(samples.filter(half).map(\.point)),
                  abs(simd_dot(fit.normal, whole.normal)) >= sameFacing else { return nil }
        }

        let toCamera = camera.position - whole.centroid
        guard simd_length(toCamera) > .ulpOfOne else { return nil }
        let normal = simd_dot(whole.normal, toCamera) >= 0 ? whole.normal : -whole.normal
        guard simd_dot(normal, simd_normalize(toCamera)) >= cos(DepthSampling.steepestViewAngleDegrees * .pi / 180) else { return nil }
        return HVACBoxDepthPlane(point: whole.centroid, normal: normal, rmsResidualMeters: whole.rmsResidualMeters, pointCount: whole.pointCount)
    }

    /// The points of the grid in the middle of the box, each depth pixel once, with depth of high confidence in range.
    private static func samples(ofBox box: HVACImageCandidate, depth: DepthImage, camera: CapturedCamera) -> [Sample] {
        let extent = ImageCornerConversion.boundingBox(of: box).map { Float($0) }
        guard extent.count == 4, extent.allSatisfy(\.isFinite), extent[2] > 0, extent[3] > 0,
              camera.imageResolution.x > 0, camera.imageResolution.y > 0 else { return [] }
        let intrinsics = DepthSampling.scaledIntrinsics(
            camera.intrinsics, imageSize: camera.imageResolution, depthSize: SIMD2(Float(depth.width), Float(depth.height))
        )
        let left = extent[0] + extent[2] * (1 - innerShare) / 2
        let top = extent[1] + extent[3] * (1 - innerShare) / 2
        let width = extent[2] * innerShare
        let height = extent[3] * innerShare
        var seen = Set<Int>()
        var samples: [Sample] = []
        for row in 0..<gridSide {
            for column in 0..<gridSide {
                let u = left + width * Float(column) / Float(gridSide - 1)
                let v = top + height * Float(row) / Float(gridSide - 1)
                let x = Int((u * Float(depth.width)).rounded())
                let y = Int((v * Float(depth.height)).rounded())
                guard let pixel = depth.pixel(x: x, y: y), seen.insert(y * depth.width + x).inserted,
                      pixel.confidence >= DepthSampling.minimumConfidence,
                      pixel.depthMeters >= DepthSampling.nearestMeters, pixel.depthMeters <= DepthSampling.farthestMeters,
                      let local = DepthSampling.cameraPoint(x: pixel.x, y: pixel.y, depthMeters: pixel.depthMeters, intrinsics: intrinsics) else { continue }
                let world = camera.cameraToWorld * SIMD4<Float>(local, 1)
                let point = SIMD3<Float>(world.x, world.y, world.z)
                guard point.x.isFinite, point.y.isFinite, point.z.isFinite else { continue }
                samples.append(Sample(row: row, column: column, point: point))
            }
        }
        return samples
    }
}

extension HVACDetectorBoxPlacement {
    /// Task 87: the box laid on the plane its depth showed: its center where the camera ray through the box's center
    /// meets that plane, its corners on the plane as for a center hit (`corners(ofBox:centerHit:surfaceNormal:camera:)`),
    /// and `facingMeasuredByDepth`, so the tracker counts its facing as measured. `boxSource` stays `detectorPlane`.
    /// Nil when the ray misses the plane.
    public static func observation(ofBox box: HVACImageCandidate, onDepthPlane plane: HVACBoxDepthPlane, camera: CapturedCamera, timestamp: TimeInterval) -> HVACWorldObservation? {
        guard let center = ImageCornerConversion.center(of: box),
              let ray = camera.ray(throughNormalizedImagePoint: SIMD2(Float(center.x), Float(center.y))),
              let hit = RayPlane.intersection(origin: ray.origin, direction: ray.direction, planePoint: plane.point, planeNormal: plane.normal)
        else { return nil }
        var made = observation(ofBox: box, centerHit: hit, surfaceNormal: plane.normal, camera: camera, timestamp: timestamp)
        made?.facingMeasuredByDepth = true
        return made
    }
}
