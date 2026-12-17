import CoreGraphics
import Foundation

/// A picture the new vent model can read one pixel at a time: red, green and blue from 0 to 1.
public protocol RFDETRPixelSource {
    var width: Int { get }
    var height: Int { get }
    func rgb(x: Int, y: Int) -> SIMD3<Float>
}

/// ARKit's camera picture: full range luma at full size, interleaved Cb and Cr at half size.
/// The colors are worked out the way Apple's own ARKit sample shows the camera (BT.601, full range).
public struct YCbCrBiPlanarSource: RFDETRPixelSource {
    public let luma: UnsafeBufferPointer<UInt8>
    public let lumaBytesPerRow: Int
    public let chroma: UnsafeBufferPointer<UInt8>
    public let chromaBytesPerRow: Int
    public let width: Int
    public let height: Int

    public init(luma: UnsafeBufferPointer<UInt8>, lumaBytesPerRow: Int, chroma: UnsafeBufferPointer<UInt8>, chromaBytesPerRow: Int, width: Int, height: Int) {
        self.luma = luma
        self.lumaBytesPerRow = lumaBytesPerRow
        self.chroma = chroma
        self.chromaBytesPerRow = chromaBytesPerRow
        self.width = width
        self.height = height
    }

    @inline(__always)
    public func rgb(x: Int, y: Int) -> SIMD3<Float> {
        let luminance = Float(luma[y * lumaBytesPerRow + x])
        let chromaIndex = (y / 2) * chromaBytesPerRow + (x / 2) * 2
        let cb = Float(chroma[chromaIndex]) - 128
        let cr = Float(chroma[chromaIndex + 1]) - 128
        let red = luminance + 1.402 * cr
        let green = luminance - 0.3441 * cb - 0.7141 * cr
        let blue = luminance + 1.772 * cb
        let color = SIMD3<Float>(red, green, blue) / 255
        return color.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
    }
}

/// A box of the new vent model: its confidence, and where it is in the upright picture
/// (normalized, origin at the top left).
public struct RFDETRVentBox: Equatable, Sendable {
    public var confidence: Float
    public var uprightRect: CGRect
}

/// Task 80: the new vent model, RF-DETR Nano (Roboflow, Apache 2.0), trained on upright pictures
/// with boxes checked by eye (docs/VENT-DETECTOR.md). Everything here is plain math so it is tested:
/// turning the camera picture upright, the shrink to the square input, the colors, and reading the
/// boxes back out.
public enum RFDETRVentModel {
    /// The model's square input, in pixels.
    public static let inputSide = 384
    /// The picture statistics the model was trained with (ImageNet's), per red, green, blue.
    public static let mean: [Float] = [0.485, 0.456, 0.406]
    public static let spread: [Float] = [0.229, 0.224, 0.225]

    /// Clockwise quarter turns that show the camera picture upright.
    public static func quarterTurns(for orientation: HVACThumbnailOrientation) -> Int {
        let degrees = Int(orientation.displayRotationDegrees.rounded())
        return (((degrees % 360) + 360) % 360) / 90
    }

    /// Fills `out` (red plane, then green, then blue, each `side` by `side`) with the camera
    /// picture turned upright and shrunk the way the model was trained: plain bilinear, no
    /// smoothing (PyTorch's `align_corners=False, antialias=False`). The model found fewer vents
    /// with a smoothed shrink (14 of 25 against 18 on the Toronto test pictures, 2026-11-24).
    public static func fillInput<Source: RFDETRPixelSource>(
        _ out: UnsafeMutableBufferPointer<Float>, side: Int, source: Source, quarterTurns: Int, normalize: Bool
    ) {
        let turns = ((quarterTurns % 4) + 4) % 4
        let uprightWidth = turns % 2 == 0 ? source.width : source.height
        let uprightHeight = turns % 2 == 0 ? source.height : source.width
        guard side > 0, uprightWidth > 0, uprightHeight > 0, out.count >= 3 * side * side else { return }
        let plane = side * side
        let scaleX = Float(uprightWidth) / Float(side)
        let scaleY = Float(uprightHeight) / Float(side)

        @inline(__always) func sample(_ ux: Int, _ uy: Int) -> SIMD3<Float> {
            switch turns {
            case 1: return source.rgb(x: uy, y: source.height - 1 - ux)
            case 2: return source.rgb(x: source.width - 1 - ux, y: source.height - 1 - uy)
            case 3: return source.rgb(x: source.width - 1 - uy, y: ux)
            default: return source.rgb(x: ux, y: uy)
            }
        }
        @inline(__always) func axis(_ index: Int, scale: Float, size: Int) -> (Int, Int, Float) {
            let position = max(0, (Float(index) + 0.5) * scale - 0.5)
            let low = min(Int(position), size - 1)
            let high = min(low + 1, size - 1)
            return (low, high, position - Float(low))
        }

        let mean = SIMD3<Float>(Self.mean[0], Self.mean[1], Self.mean[2])
        let spread = SIMD3<Float>(Self.spread[0], Self.spread[1], Self.spread[2])
        for row in 0..<side {
            let (y0, y1, fy) = axis(row, scale: scaleY, size: uprightHeight)
            for column in 0..<side {
                let (x0, x1, fx) = axis(column, scale: scaleX, size: uprightWidth)
                let top = sample(x0, y0) * (1 - fx) + sample(x1, y0) * fx
                let bottom = sample(x0, y1) * (1 - fx) + sample(x1, y1) * fx
                var color = top * (1 - fy) + bottom * fy
                if normalize { color = (color - mean) / spread }
                let index = row * side + column
                out[index] = color.x
                out[plane + index] = color.y
                out[2 * plane + index] = color.z
            }
        }
    }

    /// Task 102: the input of a model's practice prediction (the slow first one, run right after the load): a plain mid
    /// grey picture, filled the way a real picture is. An `MLMultiArray(shape:dataType:)` is not filled by Core ML
    /// (Apple's header: "The contents of the object are left uninitialized; the client must initialize it."), and on
    /// the owner's iPad (build 97) the people model's practice on such leftover memory gave an answer that wasn't usable.
    public static func fillPracticeInput(_ out: UnsafeMutableBufferPointer<Float>, side: Int) {
        fillInput(out, side: side, source: PlainGreyPicture(), quarterTurns: 0, normalize: true)
    }

    /// A small picture of one mid grey, for `fillPracticeInput`.
    private struct PlainGreyPicture: RFDETRPixelSource {
        let width = 8
        let height = 8
        func rgb(x: Int, y: Int) -> SIMD3<Float> { SIMD3(repeating: 0.5) }
    }

    /// Reads the model's outputs: `boxes` holds centre x, centre y, width, height per query as
    /// fractions of the upright picture; `logits` holds one score per class per query. A query's
    /// confidence is its best class (sigmoid). Boxes at or above `minimumConfidence`, clipped to
    /// the picture, best first; boxes that are not numbers or have no size are dropped.
    public static func decode(
        boxes: UnsafeBufferPointer<Float>, logits: UnsafeBufferPointer<Float>, queries: Int, classes: Int, minimumConfidence: Float
    ) -> [RFDETRVentBox] {
        guard queries > 0, classes > 0, boxes.count >= queries * 4, logits.count >= queries * classes else { return [] }
        var found: [RFDETRVentBox] = []
        for query in 0..<queries {
            var best = -Float.infinity
            for item in 0..<classes { best = max(best, logits[query * classes + item]) }
            let confidence = 1 / (1 + exp(-best))
            guard confidence.isFinite, confidence >= minimumConfidence else { continue }
            let cx = boxes[query * 4], cy = boxes[query * 4 + 1], w = boxes[query * 4 + 2], h = boxes[query * 4 + 3]
            guard cx.isFinite, cy.isFinite, w.isFinite, h.isFinite, w > 0, h > 0 else { continue }
            let minX = max(0, cx - w / 2), minY = max(0, cy - h / 2)
            let maxX = min(1, cx + w / 2), maxY = min(1, cy + h / 2)
            guard maxX > minX, maxY > minY else { continue }
            found.append(RFDETRVentBox(
                confidence: confidence,
                uprightRect: CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
            ))
        }
        return found.sorted { $0.confidence > $1.confidence }
    }

    /// A box in the upright picture back in the camera picture as it was taken (both normalized,
    /// origin at the top left), undoing `quarterTurns` clockwise quarter turns.
    public static func sensorRect(fromUpright rect: CGRect, quarterTurns: Int) -> CGRect {
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: return CGRect(x: rect.minY, y: 1 - rect.maxX, width: rect.height, height: rect.width)
        case 2: return CGRect(x: 1 - rect.maxX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
        case 3: return CGRect(x: 1 - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
        default: return rect
        }
    }
}
