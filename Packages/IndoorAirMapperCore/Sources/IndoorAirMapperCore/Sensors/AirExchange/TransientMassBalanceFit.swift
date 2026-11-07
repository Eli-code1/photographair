import Foundation

/// CO2 breathed out per person, in L/s, from NIST TN 2213 (Persily and Polidoro 2022), Table 3, built on
/// Persily and de Jonge (2017).
public enum PersilyGeneration {
    /// A 40-year-old 85 kg man at rest.
    public static let manAtRest = 0.0041
    /// A 40-year-old 75 kg woman at rest.
    public static let womanAtRest = 0.0032
    /// The same man at light activity: NIST's highest residential adult value, used for the breath ceiling.
    public static let manLightActivity = 0.0053
    /// The same woman at light activity.
    public static let womanLightActivity = 0.0042
    /// One adult at home, at rest: the mean of the man and the woman, since the app doesn't ask who they are.
    public static let adultAtHome = (manAtRest + womanAtRest) / 2
}

/// The cross-check: Batterman's (2017) transient mass balance over a whole stretch, people and all. One rate,
/// the start free, the background free within the house's range (380 ppm up to the stretch's lowest five-minute
/// mean, since a room that only ever gains breath can't fall below what it trades air with), and the breathing
/// fixed at Persily's rates for the people named. For the export and Diagnostics only: it leans on the people
/// count and the breathing rate, which the decay fit doesn't need.
public struct TransientMassBalanceFit: Codable, Equatable, Hashable, Sendable {
    public var ratePerHour: Double
    public var rateRange: ClosedRange<Double>
    public var rangeIsOpen: Bool
    /// The outside air that comes in, L/s: the rate times the room's volume.
    public var litersPerSecond: Double
    public var backgroundPPM: Double
    public var backgroundOnBound: Bool
    public var startPPM: Double
    public var rootMeanSquarePPM: Double
    public var points: Int
    public var perPersonLitersPerSecond: Double

    /// `occupancy` holds from each time on, oldest first; before the first, the first count holds.
    public static func fit(readings: [AirExchangeReading], occupancy: [(from: Date, people: Int)], volumeCubicMeters: Double,
                           perPersonLitersPerSecond: Double, lowestBackgroundPPM: Double = AirExchangeMethod.lowestBackgroundPPM) -> TransientMassBalanceFit? {
        guard volumeCubicMeters > 0, perPersonLitersPerSecond >= 0 else { return nil }
        let kept = readings.compactMap { reading in reading.ppm.map { (time: reading.time, ppm: $0) } }
        guard let origin = kept.first?.time else { return nil }
        let means = AirExchangeBins.means(kept, origin: origin)
        guard means.count >= 4, let lowest = means.map(\.ppm).min() else { return nil }
        let noise = AirExchangeBins.minuteNoisePPM(kept.map(\.ppm))
        let upper = max(lowest + AirExchangeMethod.boundAllowanceInErrors * noise / Double(AirExchangeBins.minimumReadingsPerBin).squareRoot(),
                        lowestBackgroundPPM)
        let bounds = lowestBackgroundPPM...upper
        // ppm an hour that the people add: N x G (L/s) x 3,600 s / 1,000 L per m3 / V x 1e6.
        let perPerson = perPersonLitersPerSecond * 3.6e6 / volumeCubicMeters
        let changes = occupancy.sorted { $0.from < $1.from }.map { (hours: max($0.from.timeIntervalSince(origin) / 3600, 0), people: $0.people) }
        let times = means.map(\.hours)
        let ppm = means.map(\.ppm)

        let rates = FreeBackgroundDecayFit.grid()
        let solved = rates.map { solve(rate: $0, times: times, ppm: ppm, changes: changes, perPerson: perPerson, bounds: bounds) }
        guard let bestIndex = solved.indices.min(by: { solved[$0].squares < solved[$1].squares }) else { return nil }
        let best = solved[bestIndex]
        let range = FreeBackgroundDecayFit.profileRange(rates: rates, squares: solved.map(\.squares), best: bestIndex, points: ppm.count)
        let rate = rates[bestIndex]
        return TransientMassBalanceFit(
            ratePerHour: rate,
            rateRange: range.range,
            rangeIsOpen: range.open,
            litersPerSecond: rate * volumeCubicMeters / 3.6,
            backgroundPPM: best.background,
            backgroundOnBound: best.background - bounds.lowerBound <= FreeBackgroundDecayFit.onBoundPPM
                || bounds.upperBound - best.background <= FreeBackgroundDecayFit.onBoundPPM,
            startPPM: best.start,
            rootMeanSquarePPM: (best.squares / Double(ppm.count)).squareRoot(),
            points: ppm.count,
            perPersonLitersPerSecond: perPersonLitersPerSecond)
    }

    /// For one rate the curve is start x e^(-rate t) + background x (1 - e^(-rate t)) + what the people added
    /// (the exact step solution between changes, from nothing), so the start and the background are a straight
    /// line, solved exactly, with the background held within its bounds as in the decay fit.
    private static func solve(rate: Double, times: [Double], ppm: [Double], changes: [(hours: Double, people: Int)],
                              perPerson: Double, bounds: ClosedRange<Double>) -> (start: Double, background: Double, squares: Double) {
        func people(at hours: Double) -> Int { changes.last { $0.hours <= hours }?.people ?? changes.first?.people ?? 0 }
        // The breath's own part at each time, stepping through every change of people and every time in order.
        var level = 0.0
        var now = 0.0
        let stops = Set(changes.map(\.hours).filter { $0 > 0 }).union(times).sorted()
        var wanted = Set(times)
        var byTime: [Double: Double] = [:]
        for stop in stops {
            let source = Double(people(at: now)) * perPerson
            let decay = exp(-rate * (stop - now))
            level = level * decay + source / rate * (1 - decay)
            now = stop
            if wanted.remove(stop) != nil { byTime[stop] = level }
        }
        let added = times.map { byTime[$0] ?? 0 }
        // y - added = start x + background (1 - x)
        var xx = 0.0, ww = 0.0, xw = 0.0, xy = 0.0, wy = 0.0
        var x = [Double](repeating: 0, count: times.count)
        var y = [Double](repeating: 0, count: times.count)
        for index in times.indices {
            x[index] = exp(-rate * times[index])
            y[index] = ppm[index] - added[index]
            let w: Double = 1 - x[index]
            xx += x[index] * x[index]
            ww += w * w
            xw += x[index] * w
            xy += x[index] * y[index]
            wy += w * y[index]
        }
        let determinant: Double = xx * ww - xw * xw
        var background: Double = determinant > 1e-12 ? (xx * wy - xw * xy) / determinant : bounds.upperBound
        background = min(max(background, bounds.lowerBound), bounds.upperBound)
        let start: Double = xx > 0 ? (xy - background * xw) / xx : 0
        var squares = 0.0
        for index in times.indices {
            let miss: Double = y[index] - start * x[index] - background * (1 - x[index])
            squares += miss * miss
        }
        return (start, background, squares)
    }
}
