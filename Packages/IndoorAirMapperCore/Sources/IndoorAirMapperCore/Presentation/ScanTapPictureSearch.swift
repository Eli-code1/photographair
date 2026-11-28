import CoreGraphics
import Foundation
import simd

/// Task 136 (the owner, 2026-11-28: "the double tap (or triple tap) for the rectangle finder doesn't really seem to be
/// working too well"). Taps where no outline is asked only the candidates the scan already kept hidden. Those come from
/// the rectangle search of the whole picture twice a second, at most 24 rectangles a picture, and a rectangle seen once
/// and not again within 10 seconds is let go; so the vent under the finger was often not among them, and nothing came
/// up. Now every such tap also looks at the camera picture under the finger at once: the rectangle search on a square of
/// the view around the tap, where a vent is a bigger part of the picture than in the whole one. What it finds goes the
/// way of every sighting (the raycast of the corners, the size and window checks, the tracker), so the rules that keep
/// windows, doors and folded vents out still hold, and the next tap (or this one, when it was the second) brings it up.
///
/// The numbers are about hands and screens, not about any building.
public enum ScanTapPictureSearchConstants {
    /// The side of the square of the camera view searched around the tap, in points: about two fifths of an iPad's
    /// shorter side, so a vent an arm's length away still fits in it whole, and a far one is several times bigger in
    /// it than in the whole picture.
    public static let regionSidePoints: Float = 400
    /// A region thinner than this share of the picture (the tap at its very edge) is not searched.
    public static let minimumRegionShare: CGFloat = 0.02
}

/// What the picture search under a tap did, for the recorder's line.
public enum ScanTapPictureSearchResult: Equatable, Sendable {
    /// It ran: the rectangles found in the region (after the drop on windows and doors of the room model), and how many
    /// of them were placed in the room and reached the tracker (all four corners on a surface, or three and the tap).
    case ran(found: Int, placed: Int)
    case notRun(NotRun)

    public enum NotRun: String, Equatable, Sendable {
        /// The vent search isn't running for this room (paused, stopped, another room).
        case searchNotRunning
        /// No camera picture now.
        case noPicture
        /// The camera isn't sure where it is (the vent search doesn't look then either).
        case notReady
        /// The tap's spot isn't in the camera picture.
        case outsideThePicture
    }

    var words: String {
        switch self {
        case let .ran(found, placed): "pictureSearch=ran found=\(found) placed=\(placed)"
        case let .notRun(reason): "pictureSearch=\(reason.rawValue)"
        }
    }
}

public enum ScanTapPictureSearch {
    /// The part of the captured picture under the tap, normalized with the origin at the top left (as ARKit's image
    /// points are): the square of `sidePoints` around the tap in the view, cut at the edges of the view and the picture.
    /// The view and the picture are of one camera, so only the directions of the view's rays matter. Nil when the tap's
    /// spot isn't in the picture.
    public static func region(
        around point: SIMD2<Float>, view: ViewCamera, picture: CapturedCamera,
        sidePoints: Float = ScanTapPictureSearchConstants.regionSidePoints
    ) -> CGRect? {
        guard point.x.isFinite, point.y.isFinite, let center = imagePoint(of: point, view: view, picture: picture),
              (0...1).contains(center.x), (0...1).contains(center.y) else { return nil }
        let half = sidePoints / 2
        let size = view.viewportSize
        let corners = [SIMD2(-half, -half), SIMD2(half, -half), SIMD2(half, half), SIMD2(-half, half)].map { offset in
            simd_clamp(point + offset, SIMD2<Float>(0, 0), size)
        }
        let points = corners.compactMap { imagePoint(of: $0, view: view, picture: picture) } + [center]
        guard points.count == 5 else { return nil }
        let minX = max(CGFloat(points.map(\.x).min() ?? 0), 0), maxX = min(CGFloat(points.map(\.x).max() ?? 1), 1)
        let minY = max(CGFloat(points.map(\.y).min() ?? 0), 0), maxY = min(CGFloat(points.map(\.y).max() ?? 1), 1)
        let share = ScanTapPictureSearchConstants.minimumRegionShare
        guard maxX - minX >= share, maxY - minY >= share else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The region in pixels of the captured image as Core Image counts them (origin at the bottom left), whole pixels.
    /// Nil for an empty one.
    public static func pixelRect(of region: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect? {
        let width = CGFloat(imageWidth), height = CGFloat(imageHeight)
        let rect = CGRect(x: region.minX * width, y: (1 - region.maxY) * height, width: region.width * width, height: region.height * height)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        return rect
    }

    /// A rectangle Vision found in the region's own picture (normalized to it, origin at its bottom left), as a
    /// rectangle of the whole captured image (`ImageCornerConversion`: origin at the top left).
    public static func candidate(
        visionTopLeft: CGPoint, visionTopRight: CGPoint, visionBottomRight: CGPoint, visionBottomLeft: CGPoint,
        confidence: Float, in region: CGRect
    ) -> HVACImageCandidate? {
        // Into the whole picture, still with Vision's origin at the bottom left.
        func whole(_ point: CGPoint) -> CGPoint {
            CGPoint(x: region.minX + point.x * region.width, y: 1 - (region.minY + (1 - point.y) * region.height))
        }
        return ImageCornerConversion.candidate(
            visionTopLeft: whole(visionTopLeft), visionTopRight: whole(visionTopRight),
            visionBottomRight: whole(visionBottomRight), visionBottomLeft: whole(visionBottomLeft), confidence: confidence
        )
    }

    /// Where a point of the view is in the captured picture: along the view's ray, a meter out from the picture's camera.
    static func imagePoint(of point: SIMD2<Float>, view: ViewCamera, picture: CapturedCamera) -> CGPoint? {
        guard let ray = view.ray(through: point), let image = picture.normalizedImagePoint(of: picture.position + ray.direction),
              image.x.isFinite, image.y.isFinite else { return nil }
        return CGPoint(x: CGFloat(image.x), y: CGFloat(image.y))
    }
}

/// Task 136: the recorder's line when repeated taps found nothing to bring up, with what was near and what the picture
/// search did, so the next flight log answers by itself why nothing came up. It starts with the line of task 115.
public struct ScanTapNothingThere: Equatable, Sendable {
    public var taps: Int
    /// The candidates the scan keeps hidden that taps may bring up (`HVACHiddenCandidatePool`).
    public var hidden: Int
    /// Of those, the ones in the camera picture now.
    public var onScreen: Int
    /// How far the nearest of those is from the tap, in points (0 when its outline holds the tap).
    public var nearestPoints: Float?
    /// The nearest candidate the pool left out, in points, and why (`HVACHiddenCandidatePool.LeftOut.reason`).
    public var leftOutPoints: Float?
    public var leftOutReason: String?
    public var pictureSearch: ScanTapPictureSearchResult

    public init(
        taps: Int, hidden: Int, onScreen: Int, nearestPoints: Float?, leftOutPoints: Float?, leftOutReason: String?,
        pictureSearch: ScanTapPictureSearchResult
    ) {
        self.taps = taps
        self.hidden = hidden
        self.onScreen = onScreen
        self.nearestPoints = nearestPoints
        self.leftOutPoints = leftOutPoints
        self.leftOutReason = leftOutReason
        self.pictureSearch = pictureSearch
    }

    public var line: String {
        func points(_ value: Float?) -> String { value.map { String(Int($0.rounded())) } ?? "none" }
        return ScanTapBringUpRule.nothingThereLine(taps: taps)
            + " hidden=\(hidden) onScreen=\(onScreen) nearestPoints=\(points(nearestPoints))"
            + " leftOutPoints=\(points(leftOutPoints)) leftOutReason=\(leftOutReason ?? "none") \(pictureSearch.words)"
    }
}
