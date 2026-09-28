import CoreVideo
import Foundation
import IndoorAirMapperCore

/// A small grayscale crop of a candidate, kept only for the opt-in training data (spec §44).
struct HVACTrainingCrop: Sendable {
    var samples: LuminanceSamples
    /// Normalized x, y, width, height in the camera image.
    var boundingBox: [Double]
}

struct AnalyzedRectangle: Sendable {
    var candidate: HVACImageCandidate
    /// Nil unless training data capture is on.
    var crop: HVACTrainingCrop?
}

struct HVACFrameAnalysisResult: Sendable {
    var rectangles: [AnalyzedRectangle]
    var detectionMilliseconds: Double
    /// Evidence for spec §45 that Vision did not run on the main thread.
    var ranOnMainThread: Bool
}

/// Everything that needs the camera image, done in one place off the main actor.
enum HVACFrameAnalysis {
    /// Owns `pixelBuffer` for the whole call: Vision reads it, then the luminance inside each
    /// rectangle is sampled while the base address is locked. Only small value types come back,
    /// so the buffer is released when this returns and no camera image outlives the call (spec §150).
    static func analyze(pixelBuffer: CVPixelBuffer, detector: any HVACDetecting, keepsCrops: Bool) async throws -> HVACFrameAnalysisResult {
        let ranOnMainThread = pthread_main_np() != 0
        let started = ContinuousClock.now
        // The captured image is in the sensor's native landscape orientation, and ARKit's
        // normalized image points are in that same orientation, so Vision gets it unrotated.
        let candidates = try await detector.detect(pixelBuffer: pixelBuffer, orientation: .up)
        let elapsed = ContinuousClock.now - started
        let milliseconds = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        return HVACFrameAnalysisResult(
            rectangles: sampleLuminance(of: pixelBuffer, for: candidates, keepsCrops: keepsCrops),
            detectionMilliseconds: milliseconds,
            ranOnMainThread: ranOnMainThread
        )
    }

    /// ARKit delivers bi-planar YCbCr. Plane 0 is full resolution luminance, the only part the
    /// grille analysis needs. Any other layout gets no grille score rather than a wrong one.
    private static func sampleLuminance(of pixelBuffer: CVPixelBuffer, for candidates: [HVACImageCandidate], keepsCrops: Bool) -> [AnalyzedRectangle] {
        guard !candidates.isEmpty else { return [] }
        guard CVPixelBufferIsPlanar(pixelBuffer), CVPixelBufferGetPlaneCount(pixelBuffer) >= 1,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
            return candidates.map { AnalyzedRectangle(candidate: $0, crop: nil) }
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0), width > 0, height > 0 else {
            return candidates.map { AnalyzedRectangle(candidate: $0, crop: nil) }
        }
        let plane = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: bytesPerRow * height)

        return candidates.map { candidate in
            guard let samples = LuminanceSampler.sample(
                plane: plane, width: width, height: height, bytesPerRow: bytesPerRow,
                quadrilateral: ImageCornerConversion.corners(of: candidate)
            ) else {
                return AnalyzedRectangle(candidate: candidate, crop: nil)
            }
            var scored = candidate
            scored.grilleScore = GrilleTextureAnalyzer.score(luminance: samples.values, width: samples.width, height: samples.height)
            let crop = keepsCrops ? HVACTrainingCrop(samples: samples, boundingBox: ImageCornerConversion.boundingBox(of: candidate)) : nil
            return AnalyzedRectangle(candidate: scored, crop: crop)
        }
    }
}
