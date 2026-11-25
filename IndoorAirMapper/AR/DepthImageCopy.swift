import ARKit
import CoreVideo
import IndoorAirMapperCore

/// Task 87: the depth picture of a camera frame copied out of ARKit's buffers, so the vent detection can read the
/// depth inside a box of the vent model after the frame is gone (`HVACDetectorBoxDepth`). Only depth and confidence
/// values, never the camera image. About 250 KB for the 256 by 192 depth map of the iPads of the project.
enum DepthImageCopy {
    /// Nil when the frame has no depth (an iPad without LiDAR) or its buffers are not the expected kind.
    static func copy(of frame: ARFrame) -> DepthImage? {
        guard let depth = frame.sceneDepth ?? frame.smoothedSceneDepth, let confidenceMap = depth.confidenceMap else { return nil }
        let depthMap = depth.depthMap
        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        guard width > 0, height > 0,
              CVPixelBufferGetPixelFormatType(depthMap) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPixelFormatType(confidenceMap) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferGetWidth(confidenceMap) == width, CVPixelBufferGetHeight(confidenceMap) == height else { return nil }
        guard CVPixelBufferLockBaseAddress(depthMap, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidenceMap, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(confidenceMap, .readOnly) }
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap), let confidenceBase = CVPixelBufferGetBaseAddress(confidenceMap) else { return nil }
        let depthRowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let confidenceRowBytes = CVPixelBufferGetBytesPerRow(confidenceMap)

        var depths = [Float](repeating: 0, count: width * height)
        var confidence = [UInt8](repeating: 0, count: width * height)
        depths.withUnsafeMutableBytes { target in
            for row in 0..<height {
                let source = depthBase.advanced(by: row * depthRowBytes)
                target.baseAddress?.advanced(by: row * width * MemoryLayout<Float32>.size).copyMemory(from: source, byteCount: width * MemoryLayout<Float32>.size)
            }
        }
        confidence.withUnsafeMutableBytes { target in
            for row in 0..<height {
                let source = confidenceBase.advanced(by: row * confidenceRowBytes)
                target.baseAddress?.advanced(by: row * width).copyMemory(from: source, byteCount: width)
            }
        }
        return DepthImage(width: width, height: height, depthMeters: depths, confidence: confidence)
    }
}
