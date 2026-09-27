import CoreGraphics

/// A small grid of 8 bit brightness values, row-major, `width * height` long.
public struct LuminanceSamples: Equatable, Sendable {
    public var values: [UInt8]
    public var width: Int
    public var height: Int

    public init(values: [UInt8], width: Int, height: Int) {
        self.values = values
        self.width = width
        self.height = height
    }
}

/// Reads the brightness inside a rectangle Vision found, for `GrilleTextureAnalyzer`.
///
/// The quadrilateral is rectified: output column u and row v are mapped through the four corners,
/// so the slats of a vent seen at a slant still run along output rows or columns. At most
/// `maximumSide` samples per side are read (nearest pixel), which keeps the work per rectangle small
/// no matter how close the camera is, and means no copy of the camera image is ever made.
public enum LuminanceSampler {
    public static let maximumSide = 64
    /// A region under two pixels on a side has no texture to read at all.
    public static let minimumSide = 2
    /// Corners further outside the image than this are not a rectangle that was seen.
    public static let outsideImageTolerance: CGFloat = 0.5

    /// `quadrilateral`: top left, top right, bottom right, bottom left, normalized with the origin at
    /// the top left of the plane. `bytesPerRow` may be larger than `width` (row padding).
    /// Returns nil for a buffer that does not match its stated size, a degenerate quadrilateral, or
    /// a region too small to judge.
    public static func sample(
        plane: UnsafeBufferPointer<UInt8>,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        quadrilateral: [CGPoint],
        maximumSide: Int = LuminanceSampler.maximumSide
    ) -> LuminanceSamples? {
        guard width > 0, height > 0, bytesPerRow >= width, maximumSide >= minimumSide,
              plane.count >= (height - 1) * bytesPerRow + width else { return nil }
        // A range check also refuses NaN, and keeps finite but absurd corners (1e12) away from Int conversion.
        let plausible = -outsideImageTolerance...(1 + outsideImageTolerance)
        guard quadrilateral.count == 4, quadrilateral.allSatisfy({ plausible.contains($0.x) && plausible.contains($0.y) }) else { return nil }

        let pixels = quadrilateral.map { CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height)) }
        let topLeft = pixels[0], topRight = pixels[1], bottomRight = pixels[2], bottomLeft = pixels[3]
        let extentX = (distance(topLeft, topRight) + distance(bottomLeft, bottomRight)) / 2
        let extentY = (distance(topLeft, bottomLeft) + distance(topRight, bottomRight)) / 2
        let outputWidth = min(maximumSide, Int(extentX.rounded()))
        let outputHeight = min(maximumSide, Int(extentY.rounded()))
        guard outputWidth >= minimumSide, outputHeight >= minimumSide else { return nil }

        var values: [UInt8] = []
        values.reserveCapacity(outputWidth * outputHeight)
        for row in 0..<outputHeight {
            let v = (CGFloat(row) + 0.5) / CGFloat(outputHeight)
            let left = interpolate(topLeft, bottomLeft, v)
            let right = interpolate(topRight, bottomRight, v)
            for column in 0..<outputWidth {
                let u = (CGFloat(column) + 0.5) / CGFloat(outputWidth)
                let point = interpolate(left, right, u)
                let x = min(width - 1, max(0, Int(point.x)))
                let y = min(height - 1, max(0, Int(point.y)))
                values.append(plane[y * bytesPerRow + x])
            }
        }
        return LuminanceSamples(values: values, width: outputWidth, height: outputHeight)
    }

    /// Convenience for tests and callers that already hold the plane as an array.
    public static func sample(
        plane: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        quadrilateral: [CGPoint],
        maximumSide: Int = LuminanceSampler.maximumSide
    ) -> LuminanceSamples? {
        plane.withUnsafeBufferPointer {
            sample(plane: $0, width: width, height: height, bytesPerRow: bytesPerRow, quadrilateral: quadrilateral, maximumSide: maximumSide)
        }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    private static func interpolate(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}
