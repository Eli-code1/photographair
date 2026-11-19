import CoreVideo
import Foundation
import ImageIO
import Vision
import IndoorAirMapperCore

/// The owner, 2026-10-27: pictures with people in them stay on the iPad. Apple's Vision, on the
/// iPad, looks for faces, people (whole and upper body), hands, and every pixel that belongs to a
/// person (person segmentation, which also finds part of a body at the edge of a picture). A scan
/// picture is the camera's own landscape image, so a person in a picture taken with the iPad
/// upright lies on their side: each picture is looked at as it is and turned a quarter both ways.
/// A face, a person or a hand at `minimumConfidence` or more, or person pixels on at least
/// `minimumPersonShare` of the picture, counts. When Vision can't read the picture or can't run any
/// one of the requests, it throws, and the Check pictures screen marks the picture as staying.
///
/// Measured 2026-10-27 on 136 of the owner's pictures (a test set only; the values were set before
/// the measurement, not tuned to it): it held back 33, about 10 of them with people, and missed
/// about 8 with part of a person (shoe tips, a hand, the edge of a shirt). It is a first pass, not
/// a promise.
///
/// Measured 2026-10-29 on the 1,019 pictures in the lab (looked at by eye, still a test set only):
/// it held back 228: about 19 with a person in the room, 14 with one reflected in a TV, 2 framed
/// photos, 9 people on a TV, 23 maybes, and 161 with no one. The person outline alone
/// held back 138 of the 161 with no one in them. Apple's `.accurate` outline gave the same answer
/// as `.balanced` on every picture, so it is not a fix. Every looser rule risks a missed person;
/// the owner chose to keep the check cautious (legal first) and let the person on the Check
/// pictures screen send the wrong holds.
struct SyncVisionPeopleCheck: SyncPeopleChecking {
    /// Low on purpose: a picture held back by mistake costs a picture for the dataset, one sent by
    /// mistake costs someone's privacy.
    static let minimumConfidence: Float = 0.3
    /// Half a percent of the picture.
    static let minimumPersonShare = 0.005
    static let orientations: [CGImagePropertyOrientation] = [.up, .left, .right]

    /// Fix round 1 (review M1): Check Pictures looks at `.utility`; the look ahead in the background passes `.background`.
    var priority: TaskPriority = .utility

    func showsPeople(imageAt url: URL) async throws -> Bool {
        try await Task.detached(priority: priority) {
            try Self.look(at: url)
        }.value
    }

    private static func look(at url: URL) throws -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for orientation in orientations {
            let faces = VNDetectFaceRectanglesRequest()
            let upper = VNDetectHumanRectanglesRequest()
            upper.upperBodyOnly = true
            let whole = VNDetectHumanRectanglesRequest()
            whole.upperBodyOnly = false
            let hands = VNDetectHumanHandPoseRequest()
            hands.maximumHandCount = 4
            let outline = VNGeneratePersonSegmentationRequest()
            outline.qualityLevel = .balanced
            outline.outputPixelFormat = kCVPixelFormatType_OneComponent8
            let handler = VNImageRequestHandler(cgImage: image, orientation: orientation)
            // Every request must run. One Vision can't run (the simulator refuses the person
            // requests, which want the iPad's Neural Engine) must never count as "no people":
            // the picture throws and stays (seen 2026-10-27: with only the face request running,
            // two pictures of a person at a drum kit came out as "can go").
            try handler.perform([faces, upper, whole, hands, outline])
            let faceScores: [Float] = (faces.results ?? []).map { $0.confidence }
            let bodyScores: [Float] = (upper.results ?? []).map { $0.confidence } + (whole.results ?? []).map { $0.confidence }
            let handScores: [Float] = (hands.results ?? []).map { $0.confidence }
            if (faceScores + bodyScores + handScores).contains(where: { $0 >= minimumConfidence }) { return true }
            if let mask = outline.results?.first?.pixelBuffer, personShare(of: mask) >= minimumPersonShare { return true }
        }
        return false
    }

    /// The share of the mask's pixels that belong to a person.
    private static func personShare(of mask: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        var person = 0
        for y in 0..<height { for x in 0..<width where base[y * row + x] > 127 { person += 1 } }
        return width * height > 0 ? Double(person) / Double(width * height) : 0
    }
}
