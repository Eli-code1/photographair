import CoreVideo
import ImageIO
import IndoorAirMapperCore

/// Finds rectangles in one camera image that might be HVAC vents (spec §42).
///
/// Differs from spec §42, which passes an ARFrame, on purpose: ARFrame is not Sendable, and keeping
/// one alive while Vision runs holds back ARKit's frame pool. The pixel buffer is the only part a
/// detector needs. Corners come back normalized with the origin at the TOP left of the image.
protocol HVACDetecting: Sendable {
    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) async throws -> [HVACImageCandidate]
}

/// Returns a fixed list, for previews and tests (spec §108).
struct MockHVACDetector: HVACDetecting {
    var candidates: [HVACImageCandidate]

    init(candidates: [HVACImageCandidate] = MockHVACDetector.centeredSquare) {
        self.candidates = candidates
    }

    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) async throws -> [HVACImageCandidate] {
        candidates
    }

    /// One square in the middle of the image, the shape a ceiling diffuser seen from below has.
    static let centeredSquare = [HVACImageCandidate(
        topLeft: CGPoint(x: 0.4, y: 0.4),
        topRight: CGPoint(x: 0.6, y: 0.4),
        bottomRight: CGPoint(x: 0.6, y: 0.6),
        bottomLeft: CGPoint(x: 0.4, y: 0.6),
        visionConfidence: 0.9
    )]
}
