import Foundation

/// Task 40: two facts of a candidate, from the pixels of its thumbnail. The app decodes the
/// thumbnail; this turns the pixel values into the two facts, so it can be tested with made-up
/// pixels. A vent is one color with darker slots; a picture has many colors, often in a frame.
public struct HVACThumbnailFacts: Equatable, Sendable {
    /// 0 for one color, 1 for many, from the spread of hue and saturation inside the rectangle.
    public var colorfulness: Double
    /// A border of another brightness all around an inside that differs from the wall, just
    /// inside the rectangle or just outside it (Vision may find either edge of a frame).
    public var hasFrame: Bool

    public init(colorfulness: Double, hasFrame: Bool) {
        self.colorfulness = colorfulness
        self.hasFrame = hasFrame
    }

    private struct Sample { var luminance: Double; var saturation: Double; var hue: Double; var value: Double }

    /// Task 55 (review B, minor 12): the heuristic knobs of the two facts, choices of task 40, not
    /// measured. Depths are shares of the rectangle, inside positive, outside negative.
    private enum Tuning {
        /// The inside is read from this share of each edge inward, so the frame's own edge is left out.
        static let insideMargin = 0.2
        /// A frame just inside the rectangle, and the wall further out.
        static let innerFrameDepths = (0.02, 0.08), innerFrameWallDepths = (-0.35, -0.12)
        /// A frame just outside the rectangle (Vision found its inner edge), and the wall beyond.
        static let outerFrameDepths = (-0.08, -0.03), outerFrameWallDepths = (-0.35, -0.18)
        /// Darker pixels say nothing of color.
        static let minimumValue = 0.15
        /// A pixel this saturated, and this strongly colored, counts as colored.
        static let minimumSaturation = 0.2, minimumChroma = 0.08
        /// How the spread of hues and the spread of saturation add up to the colorfulness.
        static let hueSpreadWeight = 1.5, saturationSpreadAllowance = 0.1, saturationSpreadWeight = 2.0
    }

    /// `rgba`: 4 bytes per pixel, rows from the top. `corners`: top left, top right, bottom
    /// right, bottom left of the rectangle, normalized in the image. Nil when there is too little
    /// to measure.
    public static func compute(rgba: [UInt8], width: Int, height: Int, corners: [HVACThumbnailPoint]) -> HVACThumbnailFacts? {
        guard width >= 8, height >= 8, rgba.count >= width * height * 4, corners.count == 4,
              corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        func sample(_ u: Double, _ v: Double) -> Sample? {
            // Bilinear over the four corners: u runs from the left edge to the right, v from the top down.
            let top = (x: corners[0].x + (corners[1].x - corners[0].x) * u, y: corners[0].y + (corners[1].y - corners[0].y) * u)
            let bottom = (x: corners[3].x + (corners[2].x - corners[3].x) * u, y: corners[3].y + (corners[2].y - corners[3].y) * u)
            let x = top.x + (bottom.x - top.x) * v, y = top.y + (bottom.y - top.y) * v
            let column = Int(x * Double(width)), row = Int(y * Double(height))
            guard column >= 0, column < width, row >= 0, row < height else { return nil }
            let index = (row * width + column) * 4
            return describe(r: Double(rgba[index]) / 255, g: Double(rgba[index + 1]) / 255, b: Double(rgba[index + 2]) / 255)
        }
        let steps = HVACDetectionConstants.thumbnailFactSamplesPerSide
        var inside: [Sample] = []
        for i in 0..<steps {
            for j in 0..<steps {
                let span = 1 - 2 * Tuning.insideMargin
                let u = Tuning.insideMargin + span * (Double(i) + 0.5) / Double(steps), v = Tuning.insideMargin + span * (Double(j) + 0.5) / Double(steps)
                if let pixel = sample(u, v) { inside.append(pixel) }
            }
        }
        guard inside.count >= steps * steps / 2 else { return nil }
        let colorfulness = colorfulness(of: inside)
        let insideLuminance = mean(inside.map(\.luminance))
        let hasFrame = frame(depths: Tuning.innerFrameDepths, wallDepths: Tuning.innerFrameWallDepths, insideLuminance: insideLuminance, sample: sample)
            || frame(depths: Tuning.outerFrameDepths, wallDepths: Tuning.outerFrameWallDepths, insideLuminance: insideLuminance, sample: sample)
        return HVACThumbnailFacts(colorfulness: colorfulness, hasFrame: hasFrame)
    }

    /// The spread of the hues of the colored pixels, weighted by how many pixels are colored, plus
    /// the spread of saturation beyond what one material shows.
    private static func colorfulness(of samples: [Sample]) -> Double {
        let bright = samples.filter { $0.value >= Tuning.minimumValue }
        guard !bright.isEmpty else { return 0 }
        let colored = bright.filter { $0.saturation >= Tuning.minimumSaturation && $0.saturation * $0.value >= Tuning.minimumChroma }
        var hueSpread = 0.0
        if !colored.isEmpty {
            var x = 0.0, y = 0.0, weights = 0.0
            for pixel in colored {
                x += cos(pixel.hue) * pixel.saturation
                y += sin(pixel.hue) * pixel.saturation
                weights += pixel.saturation
            }
            hueSpread = weights > 0 ? 1 - (x * x + y * y).squareRoot() / weights : 0
        }
        let coloredShare = Double(colored.count) / Double(bright.count)
        let saturationSpread = standardDeviation(bright.map(\.saturation))
        let value = hueSpread * coloredShare * Tuning.hueSpreadWeight
            + max(0, saturationSpread - Tuning.saturationSpreadAllowance) * Tuning.saturationSpreadWeight
        return min(1, max(0, value))
    }

    /// A band of `depths` inside (positive) or outside (negative) the rectangle's edges that is of
    /// one brightness, differs from the wall further out on every side it can be compared, and
    /// differs from the inside.
    private static func frame(depths: (Double, Double), wallDepths: (Double, Double), insideLuminance: Double, sample: (Double, Double) -> Sample?) -> Bool {
        let steps = HVACDetectionConstants.thumbnailFactSamplesPerSide
        var borderAll: [Double] = []
        var sides = 0
        var matchingSides = 0
        var borderMeans: [Double] = []
        for side in 0..<4 {
            var border: [Double] = []
            var wall: [Double] = []
            for i in 0..<steps {
                let along = (Double(i) + 0.5) / Double(steps)
                for (target, range) in [(0, depths), (1, wallDepths)] {
                    for k in 0..<3 {
                        let depth = range.0 + (range.1 - range.0) * Double(k) / 2
                        let point: (Double, Double)
                        switch side {
                        case 0: point = (along, depth)
                        case 1: point = (1 - depth, along)
                        case 2: point = (along, 1 - depth)
                        default: point = (depth, along)
                        }
                        guard let pixel = sample(point.0, point.1) else { continue }
                        if target == 0 { border.append(pixel.luminance) } else { wall.append(pixel.luminance) }
                    }
                }
            }
            guard border.count >= steps, wall.count >= steps else { continue }
            sides += 1
            borderAll += border
            let borderMean = mean(border)
            borderMeans.append(borderMean)
            if abs(borderMean - mean(wall)) >= HVACDetectionConstants.frameBrightnessDifference { matchingSides += 1 }
        }
        guard sides >= 3, matchingSides == sides, let low = borderMeans.min(), let high = borderMeans.max() else { return false }
        let borderMean = mean(borderAll)
        return high - low <= HVACDetectionConstants.frameBrightnessDifference
            && standardDeviation(borderAll) <= HVACDetectionConstants.frameMaximumBrightnessSpread
            && abs(borderMean - insideLuminance) >= HVACDetectionConstants.frameBrightnessDifference
    }

    private static func describe(r: Double, g: Double, b: Double) -> Sample {
        let high = max(r, g, b), low = min(r, g, b), chroma = high - low
        var hue = 0.0
        if chroma > 0 {
            if high == r { hue = (g - b) / chroma } else if high == g { hue = (b - r) / chroma + 2 } else { hue = (r - g) / chroma + 4 }
            hue *= .pi / 3
        }
        return Sample(luminance: 0.299 * r + 0.587 * g + 0.114 * b, saturation: high > 0 ? chroma / high : 0, hue: hue, value: high)
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let average = mean(values)
        return (values.map { ($0 - average) * ($0 - average) }.reduce(0, +) / Double(values.count)).squareRoot()
    }
}

extension HVACCandidate {
    /// Each candidate with the facts of its thumbnail (task 40) and its look (tasks 41, 52), when it
    /// has one that carries them.
    public static func addingThumbnailFacts(to candidates: [HVACCandidate], from infos: [HVACCandidateThumbnailInfo]) -> [HVACCandidate] {
        var byID: [UUID: HVACCandidateThumbnailInfo] = [:]
        for info in infos { byID[info.candidateID] = info }
        return candidates.map { candidate in
            guard let info = byID[candidate.id] else { return candidate }
            var copy = candidate
            if info.colorfulness != nil || info.hasFrame != nil {
                copy.colorfulness = info.colorfulness
                copy.hasFrame = info.hasFrame
            }
            if let labels = info.visionLabels { copy.visionLabels = labels }
            if let print = info.featurePrint { copy.featurePrint = print }
            if let look = info.ventLook {
                copy.ventLook = look
                copy.ventLookRevision = info.ventLookRevision
            }
            return copy
        }
    }
}
