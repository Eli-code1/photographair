import CoreGraphics
import Foundation
import simd

/// Which edge of the captured camera image pointed to world up when it was taken. The captured
/// image is always in the sensor's landscape orientation (image right is camera +X, image top is
/// camera +Y), whatever way the iPad was held, so a thumbnail needs this to be shown upright.
public enum HVACThumbnailOrientation: String, Codable, Sendable, CaseIterable {
    case up, rightEdgeUp, down, leftEdgeUp

    /// Clockwise rotation, in degrees, that shows the image upright.
    public var displayRotationDegrees: Double {
        switch self {
        case .up: return 0
        case .rightEdgeUp: return -90
        case .down: return 180
        case .leftEdgeUp: return 90
        }
    }

    /// Picks the image edge whose direction is closest to world up. Looking straight up or down
    /// no edge points up; any answer is then as good as another, and `.up` is used.
    public static func upright(cameraRightInWorld right: SIMD3<Float>, cameraUpInWorld up: SIMD3<Float>) -> HVACThumbnailOrientation {
        let options: [(HVACThumbnailOrientation, Float)] = [(.up, up.y), (.rightEdgeUp, right.y), (.down, -up.y), (.leftEdgeUp, -right.y)]
        guard let best = options.filter({ $0.1.isFinite }).max(by: { $0.1 < $1.1 }), best.1 > 0.1 else { return .up }
        return best.0
    }
}

/// A point in a thumbnail, normalized 0...1 with the origin at the top left of the stored image
/// (before the display rotation).
public struct HVACThumbnailPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }
}

/// What is needed to show a candidate's thumbnail: the image file itself lives in
/// `candidate-thumbnails/<candidateID>.jpg` next to hvac-candidates.json.
public struct HVACCandidateThumbnailInfo: Codable, Equatable, Sendable {
    public var candidateID: UUID
    /// The detected rectangle: top left, top right, bottom right, bottom left.
    public var corners: [HVACThumbnailPoint]
    public var orientation: HVACThumbnailOrientation
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Of the observation the thumbnail came from. A later observation replaces it only when higher.
    public var visionConfidence: Float
    /// Task 40: the facts of this picture (`HVACThumbnailFacts`). Nil in files written before.
    public var colorfulness: Double?
    public var hasFrame: Bool?
    /// Task 41: what the picture looks like to Apple's Vision (`HVACPictureLook`), made once when
    /// the picture is saved and again when it is replaced. Nil in files written before.
    public var visionLabels: [HVACVisionLabel]?
    public var featurePrint: HVACFeaturePrint?
    /// Task 52: the look of this picture to MobileCLIP (`HVACPictureLookScore`), made with the
    /// labels. Task b104: only files of build 87 and before have one, read and written back as it is;
    /// the app no longer carries the model (docs/MOBILECLIP.md).
    public var ventLook: Double?
    /// The revision of the prompt vectors that made `ventLook`, kept as an older file has it.
    public var ventLookRevision: String?

    public init(candidateID: UUID, corners: [HVACThumbnailPoint], orientation: HVACThumbnailOrientation, pixelWidth: Int, pixelHeight: Int, visionConfidence: Float) {
        self.candidateID = candidateID
        self.corners = corners
        self.orientation = orientation
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.visionConfidence = visionConfidence
    }

    /// Bug hunt 8: the first picture of each candidate, in order. A stable candidate the rules set aside is both
    /// published and unshown, and its picture, with its 768 number feature print, was written twice.
    /// Audit H7: the pictures a room carries, with those written in this session for it: a written one replaces the
    /// carried one of its candidate, new ones come after, in order.
    public static func carrying(_ carried: [HVACCandidateThumbnailInfo], written: [HVACCandidateThumbnailInfo]) -> [HVACCandidateThumbnailInfo] {
        let latest = Dictionary(written.map { ($0.candidateID, $0) }, uniquingKeysWith: { _, later in later })
        let kept = carried.map { latest[$0.candidateID] ?? $0 }
        let carriedIDs = Set(carried.map(\.candidateID))
        return eachOnce(kept + written.filter { !carriedIDs.contains($0.candidateID) })
    }

    public static func eachOnce(_ infos: [HVACCandidateThumbnailInfo]) -> [HVACCandidateThumbnailInfo] {
        var seen = Set<UUID>()
        return infos.filter { seen.insert($0.candidateID).inserted }
    }
}

/// The part of the camera image a thumbnail shows, and where the rectangle is in it.
public struct HVACThumbnailCrop: Equatable, Sendable {
    /// Normalized in the camera image, origin top left.
    public var cropRect: CGRect
    public var outputWidth: Int
    public var outputHeight: Int
    /// Top left, top right, bottom right, bottom left, normalized in the crop, origin top left.
    public var corners: [CGPoint]
}

public enum HVACThumbnailGeometry {
    /// The rectangle alone does not show what it is; the surroundings do (a lamp, a window frame).
    public static let expansionFraction: CGFloat = 0.6
    public static let maximumLongSidePixels = 480
    /// JPEG encoding costs a few milliseconds each; the best rectangles of a frame come first.
    public static let maximumEncodesPerFrame = 4

    /// Bug hunt 2: which candidates of a frame get a picture, in order: the vent model's boxes first (its
    /// confidence, 0.5 to 0.95, is not comparable with the rectangle search's, usually 1), each search's by its own
    /// confidence, at most `maximumEncodesPerFrame`. Indices into `candidates`.
    public static func encodeOrder(of candidates: [HVACImageCandidate]) -> [Int] {
        let ranked = candidates.indices.sorted { a, b in
            let aBox = candidates[a].source == .detector, bBox = candidates[b].source == .detector
            if aBox != bBox { return aBox }
            if candidates[a].visionConfidence != candidates[b].visionConfidence { return candidates[a].visionConfidence > candidates[b].visionConfidence }
            return a < b
        }
        return Array(ranked.prefix(maximumEncodesPerFrame))
    }

    /// The bounding box of the rectangle, grown by `expansionFraction` of its width and height on
    /// each side and clamped to the image. Nil for a degenerate rectangle or image.
    public static func crop(for candidate: HVACImageCandidate, imageWidth: Int, imageHeight: Int) -> HVACThumbnailCrop? {
        guard imageWidth > 0, imageHeight > 0 else { return nil }
        let corners = ImageCornerConversion.corners(of: candidate)
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let box = ImageCornerConversion.boundingBox(of: candidate).map { CGFloat($0) }
        guard box[2] > 0, box[3] > 0 else { return nil }
        let minX = max(0, box[0] - box[2] * expansionFraction)
        let minY = max(0, box[1] - box[3] * expansionFraction)
        let maxX = min(1, box[0] + box[2] * (1 + expansionFraction))
        let maxY = min(1, box[1] + box[3] * (1 + expansionFraction))
        guard maxX > minX, maxY > minY else { return nil }
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)

        let pixelWidth = rect.width * CGFloat(imageWidth)
        let pixelHeight = rect.height * CGFloat(imageHeight)
        let scale = min(1, CGFloat(maximumLongSidePixels) / max(pixelWidth, pixelHeight))
        let outputWidth = max(1, Int((pixelWidth * scale).rounded()))
        let outputHeight = max(1, Int((pixelHeight * scale).rounded()))
        let mapped = corners.map { point in
            CGPoint(
                x: min(1, max(0, (point.x - rect.minX) / rect.width)),
                y: min(1, max(0, (point.y - rect.minY) / rect.height))
            )
        }
        return HVACThumbnailCrop(cropRect: rect, outputWidth: outputWidth, outputHeight: outputHeight, corners: mapped)
    }
}

/// Kept for callers without a room model: the same pose rule as `HVACCandidateCameraPose`,
/// with no walls to stay inside.
public enum HVACCandidateSceneFraming {
    public static func camera(for candidate: HVACCandidate, viewportAspect: Float, verticalFOVRadians: Float) -> OrbitCamera {
        HVACCandidateCameraPose.camera(for: candidate, room: nil, viewportAspect: viewportAspect, verticalFOVRadians: verticalFOVRadians)
    }
}
