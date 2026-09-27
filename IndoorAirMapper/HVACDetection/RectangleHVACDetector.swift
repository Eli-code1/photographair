import CoreVideo
import ImageIO
import IndoorAirMapperCore
import Vision

/// Settings of `VNDetectRectanglesRequest`. These are starting values and have NOT been tuned on
/// real vents yet. They admit squares down to thin 5 to 1 slot diffusers, anything covering at
/// least 5 percent of the shorter image side, and corners up to 20 degrees off square, which is
/// what a vent seen at a slant looks like.
enum RectangleDetectionSettings {
    static let minimumAspectRatio: Float = 0.2
    static let maximumAspectRatio: Float = 1.0
    static let minimumSize: Float = 0.05
    static let maximumObservations = 8
    static let minimumConfidence: Float = 0.6
    static let quadratureToleranceDegrees: Float = 20
}

/// Vision rectangle detection (spec §27). Rectangles alone are not vents: lights, ceiling tiles,
/// windows, and monitors are found too (spec §28), which is why every result goes through 3D
/// projection, the tracker, and the scorer before anyone sees it.
struct RectangleHVACDetector: HVACDetecting {
    /// Runs on whatever thread calls it, never the main actor: the method is nonisolated and async,
    /// so it runs on the global concurrent executor. `perform` blocks that thread for the duration
    /// of one detection (tens of milliseconds, measured by the device self test), which is
    /// acceptable at two frames per second.
    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) async throws -> [HVACImageCandidate] {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = RectangleDetectionSettings.minimumAspectRatio
        request.maximumAspectRatio = RectangleDetectionSettings.maximumAspectRatio
        request.minimumSize = RectangleDetectionSettings.minimumSize
        request.maximumObservations = RectangleDetectionSettings.maximumObservations
        request.minimumConfidence = RectangleDetectionSettings.minimumConfidence
        request.quadratureTolerance = RectangleDetectionSettings.quadratureToleranceDegrees

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            ImageCornerConversion.candidate(
                visionTopLeft: observation.topLeft,
                visionTopRight: observation.topRight,
                visionBottomRight: observation.bottomRight,
                visionBottomLeft: observation.bottomLeft,
                confidence: observation.confidence
            )
        }
    }
}
