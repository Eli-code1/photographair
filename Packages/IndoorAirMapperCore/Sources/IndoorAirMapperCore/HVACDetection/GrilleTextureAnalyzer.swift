/// Looks for a grille's regular slats inside a Vision rectangle candidate's image region
/// (spec §30: "internally contains grille-like edges"). This is a texture cue only, feeding the
/// `grilleStructure` scoring factor; it never decides HVAC-ness by itself.
public enum GrilleTextureAnalyzer {
    /// A row or column needs at least this many crossings of the image's mean brightness before
    /// its spacing is trusted at all. Two crossings (one gap) would look "perfectly regular" by
    /// definition, which would wrongly reward an almost-flat line that just happens to wobble once.
    private static let minimumCrossingsToScore = 4

    /// luminance: row-major 8 bit samples. Returns 0...1. Regular stripes score high, flat or
    /// random areas score low.
    public static func score(luminance: [UInt8], width: Int, height: Int) -> Double {
        guard !luminance.isEmpty, width > 0, height > 0, luminance.count == width * height else {
            return 0
        }

        let mean = luminance.reduce(0.0) { $0 + Double($1) } / Double(luminance.count)

        var rowTotal = 0.0
        for row in 0..<height {
            let start = row * width
            let values = (start..<(start + width)).map { Double(luminance[$0]) }
            rowTotal += regularity(of: values, around: mean)
        }

        var columnTotal = 0.0
        for column in 0..<width {
            var values = [Double]()
            values.reserveCapacity(height)
            for row in 0..<height {
                values.append(Double(luminance[row * width + column]))
            }
            columnTotal += regularity(of: values, around: mean)
        }

        let rowRegularity = rowTotal / Double(height)
        let columnRegularity = columnTotal / Double(width)
        // A grille's slats are regular along one axis (across the slats); the other axis, running
        // along a slat, stays flat. Either axis finding the pattern is enough to call it grille-like.
        return min(1, max(rowRegularity, columnRegularity))
    }

    /// How evenly spaced a line's crossings of `mean` are, as 1 minus the coefficient of
    /// variation of the gaps between crossings. Perfectly even spacing (a real stripe pattern)
    /// scores close to 1; irregular spacing (noise) scores low; too few crossings to judge scores 0.
    private static func regularity(of values: [Double], around mean: Double) -> Double {
        guard values.count >= 2 else { return 0 }

        var crossingIndices: [Int] = []
        var isAboveMean = values[0] >= mean
        for index in 1..<values.count {
            let above = values[index] >= mean
            if above != isAboveMean {
                crossingIndices.append(index)
                isAboveMean = above
            }
        }
        guard crossingIndices.count >= minimumCrossingsToScore else { return 0 }

        var gaps: [Double] = []
        gaps.reserveCapacity(crossingIndices.count - 1)
        for index in 1..<crossingIndices.count {
            gaps.append(Double(crossingIndices[index] - crossingIndices[index - 1]))
        }

        let gapMean = gaps.reduce(0, +) / Double(gaps.count)
        guard gapMean > 0 else { return 0 }

        let variance = gaps.reduce(0.0) { $0 + ($1 - gapMean) * ($1 - gapMean) } / Double(gaps.count)
        let coefficientOfVariation = variance.squareRoot() / gapMean

        return max(0, 1 - coefficientOfVariation)
    }
}
