import Foundation
import simd

/// Where a sample for the alignment check came from.
public enum ScanSampleSource: String, Codable, Sendable {
    /// Measured in the current camera frame by the depth sensor. Live by construction.
    case depth
    /// Read from something in ARKit's own map: a plane anchor, the scene mesh, a raycast
    /// against either. Never used by the check. The case exists so that such a sample is
    /// counted and refused, and cannot pass as live.
    case anchor
}

/// One pixel of the depth map of a camera frame.
public struct DepthPixel: Equatable, Sendable {
    /// Position in the depth map, in pixels. x to the right, y down.
    public var x: Float
    public var y: Float
    /// Distance from the camera along its viewing direction.
    public var depthMeters: Float
    /// 0 low, 1 medium, 2 high (the values of ARKit's confidence map).
    public var confidence: Int

    public init(x: Float, y: Float, depthMeters: Float, confidence: Int) {
        self.x = x
        self.y = y
        self.depthMeters = depthMeters
        self.confidence = confidence
    }
}

/// A pixel with a neighbor to the right and one below, which together give a surface normal.
public struct DepthStencil: Equatable, Sendable {
    public var center: DepthPixel
    public var right: DepthPixel
    public var below: DepthPixel

    public init(center: DepthPixel, right: DepthPixel, below: DepthPixel) {
        self.center = center
        self.right = right
        self.below = below
    }
}

/// The camera of the frame that the depth map belongs to.
public struct DepthCamera: Sendable {
    /// Intrinsics for the resolution of the depth map (`DepthSampling.scaledIntrinsics`).
    public var intrinsics: simd_float3x3
    /// Pose of the camera in the world, as ARKit gives it: x right, y up, looking along -z,
    /// for the image as the sensor delivers it.
    public var cameraToWorld: simd_float4x4

    public init(intrinsics: simd_float3x3, cameraToWorld: simd_float4x4) {
        self.intrinsics = intrinsics
        self.cameraToWorld = cameraToWorld
    }
}

/// What one camera frame gave for the check.
public struct DepthSampleBatch: Sendable {
    public enum Status: String, Sendable {
        case sampled
        /// The frame had no depth map. The check cannot run on it. Nothing else is used instead.
        case noDepth
        /// No frame, or the iPad does not know its place well enough right now.
        case notAllowed
    }

    public var status: Status
    public var samples: [ScanAlignmentSample]
    /// The way the camera looked in this frame, in the world. Nil when it is not known.
    public var cameraForward: SIMD3<Float>?
    /// When the frame was captured, on the clock of the camera frames. Nil when not known.
    public var frameTime: TimeInterval?

    public init(status: Status, samples: [ScanAlignmentSample], cameraForward: SIMD3<Float>? = nil, frameTime: TimeInterval? = nil) {
        self.status = status
        self.samples = samples
        self.cameraForward = cameraForward
        self.frameTime = frameTime
    }

    /// The way the camera looked on the floor plan, as a unit vector. Nil when the camera
    /// looked nearly straight up or down, where that says nothing.
    public var heading: SIMD3<Float>? {
        guard let cameraForward else { return nil }
        let flat = SIMD3<Float>(cameraForward.x, 0, cameraForward.z)
        let length = simd_length(flat)
        let whole = simd_length(cameraForward)
        guard length.isFinite, whole.isFinite, whole > 0, length / whole >= 0.2 else { return nil }
        return flat / length
    }

    public var hadDepth: Bool {
        status == .sampled
    }
}

/// Turns pixels of the depth map of the current camera frame into positions in the room.
///
/// This is the only source of samples for the alignment check and for the position check.
/// Why: both exist to find out whether ARKit's map still lies where the real room is. A plane
/// anchor, the scene mesh, and a raycast against either are part of that map. After the map
/// moved they keep their numbers (the marker anchor did exactly that in the field), so they
/// "confirm" the room model whatever the camera really sees. The depth of the current frame
/// is measured now, by the sensor, from where the camera is now.
public enum DepthSampling {
    /// Distance between the pixels of a stencil. Larger gives a steadier normal: at 3 m the
    /// points are about 10 cm apart, and the noise of the depth is about 1 cm.
    public static let stencilPixels = 8
    public static let gridColumns = 12
    public static let gridRows = 9
    /// Only depth of high confidence is used.
    public static let minimumConfidence = 2
    /// The range in which the LiDAR sensor measures well.
    public static let nearestMeters: Float = 0.3
    public static let farthestMeters: Float = 5
    /// A surface seen at a flatter angle than this gives no sample. That also removes the
    /// edges between something near and something far, where the three pixels of a stencil
    /// lie on different surfaces.
    public static let steepestViewAngleDegrees: Float = 75

    /// The intrinsics of the camera image, for the smaller depth map.
    public static func scaledIntrinsics(_ intrinsics: simd_float3x3, imageSize: SIMD2<Float>, depthSize: SIMD2<Float>) -> simd_float3x3 {
        guard imageSize.x > 0, imageSize.y > 0 else { return intrinsics }
        let scaleX = depthSize.x / imageSize.x
        let scaleY = depthSize.y / imageSize.y
        var scaled = intrinsics
        scaled.columns.0.x *= scaleX
        scaled.columns.1.y *= scaleY
        scaled.columns.2.x *= scaleX
        scaled.columns.2.y *= scaleY
        return scaled
    }

    /// The upper left pixels of the stencils, spread over the depth map.
    public static func gridPixels(width: Int, height: Int) -> [(x: Int, y: Int)] {
        let usableWidth = width - stencilPixels - 1
        let usableHeight = height - stencilPixels - 1
        guard usableWidth >= gridColumns, usableHeight >= gridRows else { return [] }
        var pixels: [(x: Int, y: Int)] = []
        for row in 0..<gridRows {
            for column in 0..<gridColumns {
                let x = (2 * column + 1) * usableWidth / (2 * gridColumns)
                let y = (2 * row + 1) * usableHeight / (2 * gridRows)
                pixels.append((x, y))
            }
        }
        return pixels
    }

    /// The point in camera space that a pixel of the depth map shows.
    public static func cameraPoint(x: Float, y: Float, depthMeters: Float, intrinsics: simd_float3x3) -> SIMD3<Float>? {
        let focalX = intrinsics.columns.0.x
        let focalY = intrinsics.columns.1.y
        guard depthMeters.isFinite, depthMeters > 0, focalX.isFinite, focalY.isFinite, focalX > 0, focalY > 0 else { return nil }
        let centerX = intrinsics.columns.2.x
        let centerY = intrinsics.columns.2.y
        // The image has y pointing down, the camera has y pointing up and looks along -z.
        let point = SIMD3<Float>(
            (x - centerX) * depthMeters / focalX,
            -(y - centerY) * depthMeters / focalY,
            -depthMeters
        )
        return point.x.isFinite && point.y.isFinite ? point : nil
    }

    private static func worldPoint(_ pixel: DepthPixel, camera: DepthCamera) -> SIMD3<Float>? {
        guard pixel.confidence >= minimumConfidence,
              pixel.depthMeters >= nearestMeters, pixel.depthMeters <= farthestMeters,
              let local = cameraPoint(x: pixel.x, y: pixel.y, depthMeters: pixel.depthMeters, intrinsics: camera.intrinsics) else {
            return nil
        }
        let world = camera.cameraToWorld * SIMD4<Float>(local, 1)
        let point = SIMD3<Float>(world.x, world.y, world.z)
        return point.x.isFinite && point.y.isFinite && point.z.isFinite ? point : nil
    }

    /// The position and the normal of the surface at a stencil, nil when the depth cannot be
    /// trusted there. The normal points to the side of the surface that the camera sees.
    public static func sample(_ stencil: DepthStencil, camera: DepthCamera) -> ScanAlignmentSample? {
        guard let center = worldPoint(stencil.center, camera: camera),
              let right = worldPoint(stencil.right, camera: camera),
              let below = worldPoint(stencil.below, camera: camera) else {
            return nil
        }
        let translation = camera.cameraToWorld.columns.3
        let viewpoint = SIMD3<Float>(translation.x, translation.y, translation.z)
        let cross = simd_cross(right - center, below - center)
        let length = simd_length(cross)
        let distance = simd_length(viewpoint - center)
        guard length.isFinite, length > 1e-9, distance.isFinite, distance > 0 else { return nil }
        var normal = cross / length
        let toCamera = (viewpoint - center) / distance
        var facing = simd_dot(normal, toCamera)
        if facing < 0 {
            normal = -normal
            facing = -facing
        }
        guard facing >= cos(steepestViewAngleDegrees * .pi / 180) else { return nil }
        return ScanAlignmentSample(position: center, normal: normal, source: .depth, viewpoint: viewpoint)
    }

    public static func samples(_ stencils: [DepthStencil], camera: DepthCamera) -> [ScanAlignmentSample] {
        stencils.compactMap { sample($0, camera: camera) }
    }
}
