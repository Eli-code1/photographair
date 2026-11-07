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

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
