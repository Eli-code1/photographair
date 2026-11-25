import CoreImage
import CoreVideo
import Foundation
import IndoorAirMapperCore

/// A small grayscale crop of a candidate, kept only for the opt-in training data (spec §44).
struct HVACTrainingCrop: Sendable {
    var samples: LuminanceSamples
    /// Normalized x, y, width, height in the camera image.
    var boundingBox: [Double]
}

/// A small JPEG of what the camera saw around a candidate, for the review screen (Task 18).
/// It is a camera image of the room: kept on the iPad only, never exported, never logged.
struct HVACCandidateThumbnail: Sendable {
    var jpeg: Data
    /// Top left, top right, bottom right, bottom left of the rectangle, normalized in the thumbnail.
    var corners: [CGPoint]
    var orientation: HVACThumbnailOrientation
    var pixelWidth: Int
    var pixelHeight: Int
    var visionConfidence: Float
    /// Task 40: how many colors, and whether a frame, computed from this picture.
    var facts: HVACThumbnailFacts?

    func info(candidateID: UUID) -> HVACCandidateThumbnailInfo {
        var info = HVACCandidateThumbnailInfo(
            candidateID: candidateID,
            corners: corners.map(HVACThumbnailPoint.init),
            orientation: orientation,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            visionConfidence: visionConfidence
        )
        info.colorfulness = facts?.colorfulness
        info.hasFrame = facts?.hasFrame
        return info
    }
}

struct AnalyzedRectangle: Sendable {
    var candidate: HVACImageCandidate
    /// Nil unless training data capture is on.
    var crop: HVACTrainingCrop?
    /// Nil when this frame had better rectangles to encode, or the encoding failed.
    var thumbnail: HVACCandidateThumbnail?
}

/// Task 59: what the trained vent detector did on one frame.
struct HVACDetectorFrameResult: Sendable {
    /// Boxes at or above the confidence, those dropped on openings included.
    var found: Int
    var droppedOnOpenings: Int
    var milliseconds: Double
}

struct HVACFrameAnalysisResult: Sendable {
    /// The rectangles of the rectangle search and, with the switch on, the boxes of the trained
    /// detector (`HVACImageCandidate.source` says which), after the drop on openings.
    var rectangles: [AnalyzedRectangle]
    /// Task 57: rectangles of the frame on a window, a door, or an opening of the room model,
    /// dropped before the pictures and the tracker. Of the rectangle search only.
    var droppedOnOpenings = 0
    /// Task 59: nil when the detector is switched off, or its model is not available.
    var detector: HVACDetectorFrameResult?
    /// The rectangle search's time.
    var detectionMilliseconds: Double
    var thumbnailMilliseconds: Double
    /// Evidence for spec §45 that Vision did not run on the main thread.
    var ranOnMainThread: Bool
}

/// Everything that needs the camera image, done in one place off the main actor.
enum HVACFrameAnalysis {
    /// Owns `pixelBuffer` for the whole call: Vision reads it, then the luminance inside each
    /// rectangle is sampled while the base address is locked. Only small value types come back,
    /// so the buffer is released when this returns and no camera image outlives the call (spec §150).
    static func analyze(
        pixelBuffer: CVPixelBuffer,
        detector: any HVACDetecting,
        ventDetector: TrainedVentDetector? = nil,
        keepsCrops: Bool,
        orientation: HVACThumbnailOrientation,
        camera: CapturedCamera?,
        rules: HVACCandidateRoomRules?
    ) async throws -> HVACFrameAnalysisResult {
        let ranOnMainThread = pthread_main_np() != 0
        let started = ContinuousClock.now
        // The captured image is in the sensor's native landscape orientation, and ARKit's
        // normalized image points are in that same orientation, so Vision gets it unrotated.
        let found = try await detector.detect(pixelBuffer: pixelBuffer, orientation: .up)
        let elapsed = ContinuousClock.now - started
        let milliseconds = Self.milliseconds(elapsed)
        let gated = HVACRectangleGate.droppingOpenings(found, camera: camera, rules: rules)
        // Task 59: the trained detector on the same frame. Task 80: it reads the picture turned
        // upright and gives its boxes back in the camera picture as taken. Its boxes go through the
        // same drop on openings, the same pictures, and the same tracker.
        var detectorResult: HVACDetectorFrameResult?
        var kept = gated.kept
        if let ventDetector {
            let detectorStarted = ContinuousClock.now
            // A failed request of the detector costs this frame its boxes, never the rectangles
            // or the pipeline.
            let boxes: [HVACImageCandidate]?
            do {
                boxes = try ventDetector.detect(pixelBuffer: pixelBuffer, upright: orientation)
            } catch {
                AppLog.hvac.error("The trained vent detector failed on a frame: \(String(describing: error), privacy: .public)")
                boxes = nil
            }
            if let boxes {
                let detectorMilliseconds = Self.milliseconds(ContinuousClock.now - detectorStarted)
                let gatedBoxes = HVACRectangleGate.droppingOpenings(boxes, camera: camera, rules: rules)
                // Task 65: a box with a rectangle of this frame's rectangle search inside it takes
                // the rectangle's tight corners; any other box is laid on the plane of its center
                // after the raycast (`HVACDetectorBoxPlacement`), never raycast at its corners.
                // Audit PIPE-8: such a box stands for its rectangle, which is left out, so the picture is one sighting.
                kept = ImageCornerConversion.joined(boxes: gatedBoxes.kept, rectangles: gated.kept)
                detectorResult = HVACDetectorFrameResult(
                    found: boxes.count, droppedOnOpenings: gatedBoxes.droppedOnOpenings, milliseconds: detectorMilliseconds
                )
            }
        }
        let rectangles = sampleLuminance(of: pixelBuffer, for: kept, keepsCrops: keepsCrops)
        let thumbnailStart = ContinuousClock.now
        let withThumbnails = addThumbnails(to: rectangles, from: pixelBuffer, orientation: orientation)
        return HVACFrameAnalysisResult(
            rectangles: withThumbnails,
            droppedOnOpenings: gated.droppedOnOpenings,
            detector: detectorResult,
            detectionMilliseconds: milliseconds,
            thumbnailMilliseconds: Self.milliseconds(ContinuousClock.now - thumbnailStart),
            ranOnMainThread: ranOnMainThread
        )
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    /// Created once: a CIContext is expensive to make and safe to use from several threads.
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])

    /// Encodes a thumbnail for the most confident rectangles of the frame
    /// (`HVACThumbnailGeometry.maximumEncodesPerFrame`). Which candidate a rectangle belongs to is
    /// known only after the raycasts on the main actor, so the pipeline keeps a thumbnail only when
    /// it beats the one its candidate already has; the others are dropped with the frame.
    private static func addThumbnails(to rectangles: [AnalyzedRectangle], from pixelBuffer: CVPixelBuffer, orientation: HVACThumbnailOrientation) -> [AnalyzedRectangle] {
        guard !rectangles.isEmpty, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return rectangles }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        // Bug hunt 2: the vent model's boxes first, so a frame full of rectangles still pictures them.
        let chosen = Set(HVACThumbnailGeometry.encodeOrder(of: rectangles.map(\.candidate)))
        var result = rectangles
        for index in chosen {
            let candidate = rectangles[index].candidate
            guard let crop = HVACThumbnailGeometry.crop(for: candidate, imageWidth: width, imageHeight: height) else { continue }
            // Core Image puts the origin at the bottom left; the crop is normalized from the top left.
            let rect = CGRect(
                x: crop.cropRect.minX * CGFloat(width),
                y: (1 - crop.cropRect.maxY) * CGFloat(height),
                width: crop.cropRect.width * CGFloat(width),
                height: crop.cropRect.height * CGFloat(height)
            )
            guard rect.width >= 1, rect.height >= 1 else { continue }
            let scale = CGFloat(crop.outputWidth) / rect.width
            let scaled = image.cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.7]
            guard let jpeg = imageContext.jpegRepresentation(of: scaled, colorSpace: colorSpace, options: options) else { continue }
            result[index].thumbnail = HVACCandidateThumbnail(
                jpeg: jpeg,
                corners: crop.corners,
                orientation: orientation,
                pixelWidth: crop.outputWidth,
                pixelHeight: crop.outputHeight,
                visionConfidence: candidate.visionConfidence,
                facts: HVACThumbnailPixels.facts(jpeg: jpeg, corners: crop.corners)
            )
        }
        return result
    }

    /// ARKit delivers bi-planar YCbCr. Plane 0 is full resolution luminance, the only part the
    /// grille analysis needs. Any other layout gets no grille score rather than a wrong one.
    private static func sampleLuminance(of pixelBuffer: CVPixelBuffer, for candidates: [HVACImageCandidate], keepsCrops: Bool) -> [AnalyzedRectangle] {
        guard !candidates.isEmpty else { return [] }
        guard CVPixelBufferIsPlanar(pixelBuffer), CVPixelBufferGetPlaneCount(pixelBuffer) >= 1,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
            return candidates.map { AnalyzedRectangle(candidate: $0, crop: nil, thumbnail: nil) }
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0), width > 0, height > 0 else {
            return candidates.map { AnalyzedRectangle(candidate: $0, crop: nil, thumbnail: nil) }
        }
        let plane = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: bytesPerRow * height)

        return candidates.map { candidate in
            guard let samples = LuminanceSampler.sample(
                plane: plane, width: width, height: height, bytesPerRow: bytesPerRow,
                quadrilateral: ImageCornerConversion.corners(of: candidate)
            ) else {
                return AnalyzedRectangle(candidate: candidate, crop: nil, thumbnail: nil)
            }
            var scored = candidate
            scored.grilleScore = GrilleTextureAnalyzer.score(luminance: samples.values, width: samples.width, height: samples.height)
            let crop = keepsCrops ? HVACTrainingCrop(samples: samples, boundingBox: ImageCornerConversion.boundingBox(of: candidate)) : nil
            return AnalyzedRectangle(candidate: scored, crop: crop, thumbnail: nil)
        }
    }
}
