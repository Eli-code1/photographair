import CoreVideo
import ImageIO
import IndoorAirMapperCore
import Vision

/// Settings of `VNDetectRectanglesRequest`. Starting values, only the aspect ratio has been looked
/// at against real vents (task 40). They admit squares down to long 10 to 1 shapes, anything
/// covering at least 5 percent of the shorter image side, and corners up to 20 degrees off
/// square, which is what a vent seen at a slant looks like.
enum RectangleDetectionSettings {
    /// Task 40: 0.1, was 0.2. The owner's floor register is 0.06 by 0.32 m, a ratio of 0.19, so
    /// Vision never reported it whole, only its groups of slats. Registers sold in the United
    /// States (2 by 10 to 4 by 14 inches) have ratios of 0.14 to 0.4. The cost: more long shapes
    /// per frame (edges of boards, baseboards, door frames), which the rules of the candidate
    /// selection take out. In debug builds `-selfTestMinimumAspectRatio 0.2` sets another value,
    /// so the detection time of both can be measured on one build (the `hvac` self test).
    static let minimumAspectRatio: Float = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-selfTestMinimumAspectRatio"), arguments.indices.contains(index + 1),
           let value = Float(arguments[index + 1]), value > 0, value <= 1 {
            return value
        }
        #endif
        return 0.1
    }()
    static let maximumAspectRatio: Float = 1.0
    static let minimumSize: Float = 0.05
    /// Task 57: 24, was 8. On the owner's synthetic pictures the 8 went to windows, door frames,
    /// and cabinet doors first, and only 24 of 63 vents were found (task 57's spike on the synthetic set).
    /// Rectangles on the room model's windows and doors are now dropped before they take a picture
    /// slot or a tracker slot (`HVACRectangleGate`). The cost per frame is measured by the self test `hvac`.
    static let maximumObservations = 24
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
