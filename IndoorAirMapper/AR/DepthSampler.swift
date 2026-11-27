import ARKit
import CoreVideo
import IndoorAirMapperCore

/// Samples for the alignment check and the position check. Separate from `Raycasting`, because
/// the checks must be able to measure while placing is locked and while the frame is unverified.
protocol ScanSampling {
    /// Positions on the surfaces that the camera sees right now, measured by the depth sensor
    /// in the current camera frame. Never a raycast, never a plane anchor, never the mesh.
    @MainActor func depthSamples() -> DepthSampleBatch
}

/// Reads the depth map of the current camera frame and hands its values to the package
/// (`DepthSampling`), which turns them into positions in the room.
///
/// Why not raycasts: a raycast is answered from ARKit's own map (plane anchors, the mesh).
/// After the map moved, those keep their numbers, so they agree with the room model whatever
/// the camera really sees. That is how a position came to be stored 1.247 m off in the field.
@MainActor
final class DepthSampler: ScanSampling {
    private let sessionManager: ARSessionManager

    init(sessionManager: ARSessionManager) {
        self.sessionManager = sessionManager
    }

    /// The frame and its buffers are used inside this function only. What is needed of them
    /// (three depth values and three confidence values per point of the grid) is copied.
    func depthSamples() -> DepthSampleBatch {
        guard let frame = sessionManager.currentFrameWhileRunning else {
            return DepthSampleBatch(status: .notAllowed, samples: [])
        }
        // A frame that was captured before the app last moved the world origin shows the room
        // in the frame of before. Measured: the frame at hand can lag by one. Frames up to 0.2 s after
        // the move are left out as a margin, the same as for the marker keeper (`AppOriginMove`).
        guard sessionManager.isFromAfterTheLastOriginChange(frameTime: frame.timestamp) else {
            return DepthSampleBatch(status: .notAllowed, samples: [])
        }
        let tracking = ARSessionStatus.condition(of: frame.camera.trackingState)
        guard sessionManager.isVerificationSamplingAllowed(tracking: tracking) else {
            return DepthSampleBatch(status: .notAllowed, samples: [])
        }
        guard let depth = frame.sceneDepth ?? frame.smoothedSceneDepth, let confidence = depth.confidenceMap else {
            return DepthSampleBatch(status: .noDepth, samples: [])
        }
        let stencils = Self.stencils(depthMap: depth.depthMap, confidenceMap: confidence)
        guard !stencils.isEmpty else {
            return DepthSampleBatch(status: .noDepth, samples: [])
        }
        let image = frame.camera.imageResolution
        let camera = DepthCamera(
            intrinsics: DepthSampling.scaledIntrinsics(
                frame.camera.intrinsics,
                imageSize: SIMD2(Float(image.width), Float(image.height)),
                depthSize: SIMD2(Float(CVPixelBufferGetWidth(depth.depthMap)), Float(CVPixelBufferGetHeight(depth.depthMap)))
            ),
            cameraToWorld: frame.camera.transform
        )
        // An ARKit camera looks along its local minus Z axis.
        let backward = frame.camera.transform.columns.2
        return DepthSampleBatch(
            status: .sampled,
            samples: DepthSampling.samples(stencils, camera: camera),
            cameraForward: -SIMD3(backward.x, backward.y, backward.z),
            frameTime: frame.timestamp
        )
    }

    private static func stencils(depthMap: CVPixelBuffer, confidenceMap: CVPixelBuffer) -> [DepthStencil] {
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        guard CVPixelBufferGetPixelFormatType(depthMap) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPixelFormatType(confidenceMap) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferGetWidth(confidenceMap) == width, CVPixelBufferGetHeight(confidenceMap) == height else {
            return []
        }
        guard CVPixelBufferLockBaseAddress(depthMap, .readOnly) == kCVReturnSuccess else { return [] }
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidenceMap, .readOnly) == kCVReturnSuccess else { return [] }
        defer { CVPixelBufferUnlockBaseAddress(confidenceMap, .readOnly) }
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap),
              let confidenceBase = CVPixelBufferGetBaseAddress(confidenceMap) else {
            return []
        }
        let depthRowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let confidenceRowBytes = CVPixelBufferGetBytesPerRow(confidenceMap)

        func pixel(_ x: Int, _ y: Int) -> DepthPixel {
            let depth = depthBase.load(fromByteOffset: y * depthRowBytes + x * MemoryLayout<Float32>.size, as: Float32.self)
            let confidence = confidenceBase.load(fromByteOffset: y * confidenceRowBytes + x, as: UInt8.self)
            return DepthPixel(x: Float(x), y: Float(y), depthMeters: depth, confidence: Int(confidence))
        }

        let step = DepthSampling.stencilPixels
        return DepthSampling.gridPixels(width: width, height: height).map { node in
            DepthStencil(center: pixel(node.x, node.y), right: pixel(node.x + step, node.y), below: pixel(node.x, node.y + step))
        }
    }
}
