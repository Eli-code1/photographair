import Foundation

/// One minute of a CO2 monitor's log as the air exchange method reads it: the time, the CO2 (nil when the
/// sensor gave none that minute) and the temperature (nil likewise). The screening reads these raw minutes;
/// the fit reads their five-minute means.
public struct AirExchangeReading: Codable, Equatable, Hashable, Sendable {
    public var time: Date
    public var ppm: Double?
    public var temperatureCelsius: Double?

    public init(time: Date, ppm: Double?, temperatureCelsius: Double?) {
        self.time = time
        self.ppm = ppm
        self.temperatureCelsius = temperatureCelsius
    }

    public init(_ reading: CO2Reading) {
        self.init(time: reading.time, ppm: reading.co2PPM.map(Double.init), temperatureCelsius: reading.temperatureCelsius)
    }
}

/// Five-minute means and the minute-to-minute noise of a stretch.
enum AirExchangeBins {
    /// Batterman (2017) recommends 5 to 10 minute averages for decay fits: one-minute residuals are strongly
    /// correlated, which makes a range from them too narrow.
    static let binMinutes = 5.0
    /// A mean needs most of its five minutes: three, so one or two lost minutes don't lose the mean.
    static let minimumReadingsPerBin = 3
    /// The sensor gives whole ppm, so no stretch is quieter than this.
    static let noiseFloorPPM = 1.0

    /// Means of the readings in each five minutes from `origin`, each at the mean time of its readings, in hours
    /// from `origin`. A five minutes with fewer than three readings is left out.
    static func means(_ readings: [(time: Date, ppm: Double)], origin: Date) -> [(hours: Double, ppm: Double)] {
        var bins: [Int: (seconds: Double, ppm: Double, count: Int)] = [:]
        for reading in readings {
            let seconds = reading.time.timeIntervalSince(origin)
            guard seconds >= 0 else { continue }
            let bin = Int(seconds / (binMinutes * 60))
            let sum = bins[bin] ?? (0, 0, 0)
            bins[bin] = (sum.seconds + seconds, sum.ppm + reading.ppm, sum.count + 1)
        }
        return bins.keys.sorted().compactMap { key in
            guard let sum = bins[key], sum.count >= minimumReadingsPerBin else { return nil }
            return (sum.seconds / Double(sum.count) / 3600, sum.ppm / Double(sum.count))
        }
    }

    /// The minute-to-minute noise of a stretch in ppm: the spread of the steps from one reading to the next,
    /// less their median (the stretch's own slope), taken robustly (1.4826 times the median absolute deviation)
    /// and divided by the square root of two, since a step holds the noise of two readings.
    static func minuteNoisePPM(_ ppm: [Double]) -> Double {
        guard ppm.count >= 3 else { return noiseFloorPPM }
        let steps = zip(ppm.dropFirst(), ppm).map { $0 - $1 }
        let middle = median(steps)
        let spread = 1.4826 * median(steps.map { abs($0 - middle) }) / 2.0.squareRoot()
        return max(spread, noiseFloorPPM)
    }

    /// Task b92: the noise of the level, in ppm: the spread of the differences between readings five minutes apart
    /// (within 20 seconds), less their median (the stretch's own slope), taken robustly as the minute noise is and
    /// divided by the square root of two. Noise that carries from one minute to the next shows here and not in the
    /// steps between minutes. The minute noise's floor where there are too few pairs.
    static func levelNoisePPM(_ readings: [(time: Date, ppm: Double)]) -> Double {
        let target = Double(readingsPerMean) * 60
        var differences: [Double] = []
        var later = 0
        for index in readings.indices {
            later = max(later, index + 1)
            while later < readings.count && readings[later].time.timeIntervalSince(readings[index].time) < target - 20 { later += 1 }
            guard later < readings.count, readings[later].time.timeIntervalSince(readings[index].time) <= target + 20 else { continue }
            differences.append(readings[later].ppm - readings[index].ppm)
        }
        guard differences.count >= minimumPairsPerLag else { return noiseFloorPPM }
        let middle = median(differences)
        return max(1.4826 * median(differences.map { abs($0 - middle) }) / 2.0.squareRoot(), noiseFloorPPM)
    }

    /// The readings a five-minute mean holds at one a minute.
    static let readingsPerMean = 5
    /// The short lags, in minutes, the means' noise is read from: within a mean, and one past it.
    static let shortLags = 1...5
    /// A lag needs this many pairs of readings, or the means' noise isn't read (the caller keeps the old one).
    static let minimumPairsPerLag = 20
    /// The most the minute noise is taken to carry from one minute to the next: the same 0.9 the range's
    /// correlation is held to.
    static let largestCarry = 0.9

    /// The variance of a mean of five readings whose noise has variance `sill` and carries `carry` from one minute
    /// to the next (an AR(1)): (sill / 25) x (5 + 2 x the sum over k from 1 to 4 of (5 - k) x carry^k).
    static func meanVariance(sill: Double, carry: Double) -> Double {
        let count = Double(readingsPerMean)
        var together = count
        for lag in 1..<readingsPerMean { together += 2 * Double(readingsPerMean - lag) * pow(carry, Double(lag)) }
        return sill * together / (count * count)
    }

    /// The noise of a five-minute mean in ppm, from the minute readings less the fitted curve (task b86, the
    /// re-review's concern 1). The steps between readings see only the part of the noise that changes from one
    /// minute to the next, so noise that carries (a sensor that smooths, air that wanders for a few minutes) read as
    /// a bad fit. Here the differences 1 to 5 minutes apart give the noise's variogram at each lag (half their mean
    /// square, taken robustly as the minute noise is); an AR(1) is fitted to those five (the carry on a grid from 0
    /// to 0.9, the sill by least squares for each); and the variance of a mean of five follows from it. A bend in
    /// the curve hardly moves a difference five minutes across, so a bend still counts against the fit. Nil when a
    /// lag has fewer than 20 pairs. Also gives the carry the AR(1) found.
    static func meanNoise(residuals: [(time: Date, ppm: Double)]) -> (meanNoisePPM: Double, carry: Double)? {
        let sorted = residuals.sorted { $0.time < $1.time }
        var variogram: [Double] = []
        for lag in shortLags {
            let target = Double(lag) * 60
            var differences: [Double] = []
            var later = 0
            for index in sorted.indices {
                later = max(later, index + 1)
                while later < sorted.count && sorted[later].time.timeIntervalSince(sorted[index].time) < target - 20 { later += 1 }
                guard later < sorted.count, sorted[later].time.timeIntervalSince(sorted[index].time) <= target + 20 else { continue }
                differences.append(sorted[later].ppm - sorted[index].ppm)
            }
            guard differences.count >= minimumPairsPerLag else { return nil }
            let middle = median(differences)
            let spread = 1.4826 * median(differences.map { abs($0 - middle) })
            variogram.append(spread * spread / 2)
        }
        var best: (carry: Double, sill: Double, misses: Double) = (0, 0, .infinity)
        for hundredth in 0...Int((largestCarry * 100).rounded()) {
            let carry = Double(hundredth) / 100
            let shape: [Double] = shortLags.map { 1 - pow(carry, Double($0)) }
            let across: Double = zip(shape, variogram).map { $0 * $1 }.reduce(0, +)
            let square: Double = shape.map { $0 * $0 }.reduce(0, +)
            let sill: Double = square > 0 ? across / square : 0
            let misses: Double = zip(shape, variogram).map { (sill * $0 - $1) * (sill * $0 - $1) }.reduce(0, +)
            if misses < best.misses { best = (carry, sill, misses) }
        }
        let floor: Double = noiseFloorPPM / Double(readingsPerMean).squareRoot()
        let meanNoise: Double = max(meanVariance(sill: best.sill, carry: best.carry).squareRoot(), floor)
        return (meanNoise, best.carry)
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
