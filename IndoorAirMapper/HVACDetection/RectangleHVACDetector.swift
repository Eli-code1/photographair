import CoreImage
import CoreVideo
import Foundation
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

/// Task 136: the rectangle search on the part of the camera picture under a tap (`ScanTapPictureSearch.area`), with
/// the scan's own settings. That part is cut out and searched as a picture of its own, so a vent is a bigger share of
/// it (Vision's sizes count from the picture it reads); Vision's numbers are then of the cut whatever it does with a
/// region of interest (checked on the Mac Studio in tasks 136 and its review). The corners come back in the whole
/// picture, as every detector's do. Review 1, important 2: only the few rectangles at the finger are handed on
/// (`ScanTapPictureSearch.atTheFinger`), so a tap never fills the tracker with what lies elsewhere in the square;
/// `counts` says how many the search found in all. Review 2, minor 3: the room model's windows and doors are dropped
/// before the few are chosen (`camera`, `rules`), so a window's rectangles never take a vent's slots.
struct TapRegionRectangleDetector: HVACDetecting {
    let area: ScanTapPictureSearchArea
    let camera: CapturedCamera?
    let rules: HVACCandidateRoomRules?
    let counts: TapRegionCounts

    /// Created once: a CIContext is expensive to make and safe to use from several threads.
    private static let context = CIContext(options: [.cacheIntermediates: false])

    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) async throws -> [HVACImageCandidate] {
        try Task.checkCancellation()
        guard let rect = ScanTapPictureSearch.pixelRect(
            of: area.region, imageWidth: CVPixelBufferGetWidth(pixelBuffer), imageHeight: CVPixelBufferGetHeight(pixelBuffer)
        ), let cut = Self.context.createCGImage(CIImage(cvPixelBuffer: pixelBuffer), from: rect) else { return [] }
        // The cut is of whole pixels; its corners are mapped back with the region it really covers.
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer)), height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let covered = CGRect(x: rect.minX / width, y: 1 - rect.maxY / height, width: rect.width / width, height: rect.height / height)
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = RectangleDetectionSettings.minimumAspectRatio
        request.maximumAspectRatio = RectangleDetectionSettings.maximumAspectRatio
        request.minimumSize = RectangleDetectionSettings.minimumSize
        request.maximumObservations = RectangleDetectionSettings.maximumObservations
        request.minimumConfidence = RectangleDetectionSettings.minimumConfidence
        request.quadratureTolerance = RectangleDetectionSettings.quadratureToleranceDegrees
        // Review 1, minor 3: a search let go (the capture ended) stops Vision too.
        let box = VisionRequestBox(request: request)
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: cut, orientation: orientation, options: [:]).perform([box.request])
        } onCancel: {
            box.request.cancel()
        }
        try Task.checkCancellation()
        let found = (request.results ?? []).compactMap { observation in
            ScanTapPictureSearch.candidate(
                visionTopLeft: observation.topLeft, visionTopRight: observation.topRight,
                visionBottomRight: observation.bottomRight, visionBottomLeft: observation.bottomLeft,
                confidence: observation.confidence, in: covered
            )
        }
        let atTheFinger = ScanTapPictureSearch.atTheFinger(found, in: area, camera: camera, rules: rules).kept
        counts.set(found: found.count, atTheFinger: atTheFinger.count)
        return atTheFinger
    }
}

/// Task 136: how many rectangles the search under a tap found in its square, and how many of them at the finger. Written
/// once by the detection task and read after it ended.
final class TapRegionCounts: @unchecked Sendable {
    private let lock = NSLock()
    private var values = (found: 0, atTheFinger: 0)

    func set(found: Int, atTheFinger: Int) {
        lock.lock()
        values = (found, atTheFinger)
        lock.unlock()
    }

    var current: (found: Int, atTheFinger: Int) {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

/// A Vision request handed to the cancellation handler, which may run on another thread; `cancel()` is safe there.
private struct VisionRequestBox: @unchecked Sendable {
    let request: VNRequest
}
