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

    public init(candidateID: UUID, corners: [HVACThumbnailPoint], orientation: HVACThumbnailOrientation, pixelWidth: Int, pixelHeight: Int, visionConfidence: Float) {
        self.candidateID = candidateID
        self.corners = corners
        self.orientation = orientation
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.visionConfidence = visionConfidence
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

/// Where the camera looks from when a candidate is shown in the 3D room model: in front of the
/// candidate, along its normal (the side the camera saw it from), far enough for it to fill part of the view.
public enum HVACCandidateSceneFraming {
    public static let minimumDistanceMeters: Float = 1.5
    /// The candidate's longer side takes at most this fraction of the shorter viewport axis.
    public static let fillFraction: Float = 0.35
    private static let minElevation: Float = -5 * .pi / 180
    private static let maxElevation: Float = 89.9 * .pi / 180

    public static func camera(for candidate: HVACCandidate, viewportAspect: Float, verticalFOVRadians: Float) -> OrbitCamera {
        let center = candidate.center.simd
        let length = simd_length(candidate.normal.simd)
        let normal = length.isFinite && length > 1e-4 ? candidate.normal.simd / length : SIMD3<Float>(0, 0, 1)
        let fov = verticalFOVRadians.isFinite && verticalFOVRadians > 0.01 ? verticalFOVRadians : 50 * .pi / 180
        let aspect = viewportAspect.isFinite && viewportAspect > 0.01 ? viewportAspect : 1
        let tanHalf = tan(fov / 2) * min(1, aspect)
        let side = max(candidate.widthMeters, candidate.heightMeters)
        let sizeDistance = side.isFinite ? side / 2 / (tanHalf * fillFraction) : 0
        let elevation = min(max(asin(max(-1, min(1, normal.y))), minElevation), maxElevation)
        // A normal pointing straight up or down has no horizontal direction; any azimuth works.
        let azimuth = abs(normal.x) + abs(normal.z) > 1e-4 ? atan2(normal.x, normal.z) : Float.pi / 4
        return OrbitCamera(
            target: center,
            distance: min(60, max(minimumDistanceMeters, sizeDistance)),
            azimuthRadians: azimuth,
            elevationRadians: elevation
        )
    }
}
