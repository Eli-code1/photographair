import CoreGraphics

/// Moves rectangle corners from Vision's image coordinates to the coordinates ARKit raycasts use.
///
/// Vision reports normalized points with the origin at the BOTTOM left of the image. ARKit's
/// `ARFrame.raycastQuery(from:)` takes normalized points in the captured image with the origin at
/// the TOP left. The captured image is in the sensor's native landscape orientation and is given
/// to Vision with orientation `.up`, so the only difference is the direction of y. If the image
/// were ever passed to Vision rotated, this mapping would be wrong, and the device self test's
/// center raycast check (corner mapping proof) would show it as a large distance.
public enum ImageCornerConversion {
    /// Vision corners may lie a little outside the image. Anything beyond this is not a rectangle
    /// Vision actually saw, so it is refused instead of clamped into a made-up shape.
    public static let outsideImageTolerance: CGFloat = 0.02

    public static func imagePoint(fromVision point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: 1 - point.y)
    }

    /// Vision's corner names already mean the visual corners of the upright image, so each corner
    /// keeps its role and only y changes. Returns nil for non-finite or far out of image corners.
    public static func candidate(
        visionTopLeft: CGPoint,
        visionTopRight: CGPoint,
        visionBottomRight: CGPoint,
        visionBottomLeft: CGPoint,
        confidence: Float
    ) -> HVACImageCandidate? {
        let corners = [visionTopLeft, visionTopRight, visionBottomRight, visionBottomLeft].map(imagePoint(fromVision:))
        let range = -outsideImageTolerance...(1 + outsideImageTolerance)
        guard confidence.isFinite, corners.allSatisfy({ range.contains($0.x) && range.contains($0.y) }) else {
            // NaN fails every range check, so non-finite corners are refused here too.
            return nil
        }
        return HVACImageCandidate(
            topLeft: corners[0],
            topRight: corners[1],
            bottomRight: corners[2],
            bottomLeft: corners[3],
            visionConfidence: confidence
        )
    }

    /// Task 59: a box of the trained vent detector (`VNRecognizedObjectObservation.boundingBox`,
    /// normalized, origin at the bottom left) as an image candidate: the four corners of the box,
    /// source `detector`, the shape of its label. Refused as a rectangle of Vision is.
    public static func candidate(visionBoundingBox box: CGRect, confidence: Float, shape: HVACCandidateShape) -> HVACImageCandidate? {
        guard box.minX.isFinite, box.minY.isFinite, box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
        guard var made = candidate(
            visionTopLeft: CGPoint(x: box.minX, y: box.maxY),
            visionTopRight: CGPoint(x: box.maxX, y: box.maxY),
            visionBottomRight: CGPoint(x: box.maxX, y: box.minY),
            visionBottomLeft: CGPoint(x: box.minX, y: box.minY),
            confidence: confidence
        ) else { return nil }
        made.source = .detector
        made.shape = shape
        return made
    }

    /// Task 65: a rectangle of the rectangle search inside a box of the detector gives the box tight
    /// corners when it covers at least this share of the box's area.
    public static let tightRectangleMinimumAreaShare: CGFloat = 0.6
    /// How far, normalized, a corner of that rectangle may lie outside the box and still be inside.
    public static let insideBoxTolerance: CGFloat = 0.005

    /// Task 65: a box of the trained detector with tight corners when the rectangle search found a
    /// rectangle inside it of at least `tightRectangleMinimumAreaShare` of its area (the largest of
    /// those): the rectangle's corners, with the box's confidence, source, and shape, and
    /// `boxSource` `rectangle`. Otherwise the box as it is, with `boxSource` `detectorPlane`: it is
    /// then laid on the plane of its center (`HVACDetectorBoxPlacement`). Only rectangles of the
    /// rectangle search count.
    /// Audit PIPE-8: the rectangles and the boxes of one picture, each thing once. A box that takes a rectangle's corners
    /// (`tightened`) stands for that rectangle, which is left out, so one picture adds one sighting, not two.
    public static func joined(boxes: [HVACImageCandidate], rectangles: [HVACImageCandidate]) -> [HVACImageCandidate] {
        let tightenedBoxes = boxes.map { tightened($0, by: rectangles) }
        let taken = tightenedBoxes.filter { $0.boxSource == .rectangle }.map { corners(of: $0) }
        return rectangles.filter { !taken.contains(corners(of: $0)) } + tightenedBoxes
    }

    public static func tightened(_ box: HVACImageCandidate, by rectangles: [HVACImageCandidate]) -> HVACImageCandidate {
        var result = box
        result.boxSource = .detectorPlane
        let bounds = boundingBox(of: box)
        let boxArea = area(of: box)
        guard boxArea > 0, boxArea.isFinite else { return result }
        let minX = CGFloat(bounds[0]) - insideBoxTolerance, maxX = CGFloat(bounds[0] + bounds[2]) + insideBoxTolerance
        let minY = CGFloat(bounds[1]) - insideBoxTolerance, maxY = CGFloat(bounds[1] + bounds[3]) + insideBoxTolerance
        let inside = rectangles.filter { rectangle in
            rectangle.source == .rectangle
                && corners(of: rectangle).allSatisfy { $0.x >= minX && $0.x <= maxX && $0.y >= minY && $0.y <= maxY }
                && area(of: rectangle) >= tightRectangleMinimumAreaShare * boxArea
        }
        guard let best = inside.max(by: { area(of: $0) < area(of: $1) }) else { return result }
        result.topLeft = best.topLeft
        result.topRight = best.topRight
        result.bottomRight = best.bottomRight
        result.bottomLeft = best.bottomLeft
        result.boxSource = .rectangle
        return result
    }

    /// The area of the four corners in normalized image units (the shoelace formula); 0 for
    /// corners that are not finite.
    public static func area(of candidate: HVACImageCandidate) -> CGFloat {
        let points = corners(of: candidate)
        var twice: CGFloat = 0
        for index in points.indices {
            let current = points[index], next = points[(index + 1) % points.count]
            twice += current.x * next.y - next.x * current.y
        }
        let result = abs(twice) / 2
        return result.isFinite ? result : 0
    }

    /// Top left, top right, bottom right, bottom left: the order `WorldRectangleEstimator` expects.
    public static func corners(of candidate: HVACImageCandidate) -> [CGPoint] {
        [candidate.topLeft, candidate.topRight, candidate.bottomRight, candidate.bottomLeft]
    }

    /// Where the diagonals cross. A perspective projection keeps straight lines straight, so this is
    /// the image of the real rectangle's center, which the mean of the four image corners is not.
    /// Nil when the diagonals are parallel or the corners coincide.
    public static func center(of candidate: HVACImageCandidate) -> CGPoint? {
        let p = candidate.topLeft
        let r = CGPoint(x: candidate.bottomRight.x - p.x, y: candidate.bottomRight.y - p.y)
        let q = candidate.topRight
        let s = CGPoint(x: candidate.bottomLeft.x - q.x, y: candidate.bottomLeft.y - q.y)
        let denominator = r.x * s.y - r.y * s.x
        guard denominator.isFinite, abs(denominator) > 1e-12 else { return nil }
        let t = ((q.x - p.x) * s.y - (q.y - p.y) * s.x) / denominator
        let center = CGPoint(x: p.x + t * r.x, y: p.y + t * r.y)
        guard center.x.isFinite, center.y.isFinite else { return nil }
        return center
    }

    /// Normalized x, y, width, height of the axis aligned box around the corners, the form
    /// `HVACTrainingSample.boundingBox` stores.
    public static func boundingBox(of candidate: HVACImageCandidate) -> [Double] {
        let corners = corners(of: candidate)
        let xs = corners.map { Double($0.x) }
        let ys = corners.map { Double($0.y) }
        let minX = xs.min() ?? 0
        let minY = ys.min() ?? 0
        return [minX, minY, (xs.max() ?? 0) - minX, (ys.max() ?? 0) - minY]
    }
}
