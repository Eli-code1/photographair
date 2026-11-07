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
    /// The least anyone in a room breathes out, about 0.002 L/s: a child at rest or an adult asleep (judgment from
    /// Persily and de Jonge 2017, whose rates for children and for sleep fall about there).
    public static let lowestPerson = 0.002
    /// One adult at home, at rest: the mean of the man and the woman, since the app doesn't ask who they are.
    public static let adultAtHome = (manAtRest + womanAtRest) / 2
    /// From the woman at rest to the man at light activity: the box the breathing is fitted in, as Batterman
    /// (2017) boxes activity to 1.2 to 1.6 met, so the fit can't explain a room by breathing no adult does.
    public static let adultRange = womanAtRest...manLightActivity
}

/// The cross-check: Batterman's (2017) transient mass balance over a whole stretch, people and all. One rate,
/// the start free, the background free within the house's range (380 ppm up to the stretch's lowest five-minute
/// mean, since a room that only ever gains breath can't fall below what it trades air with), and the breathing
/// per person free within `perPersonRange` (Persily's adult range by default; a single value holds it fixed).
/// It leans on the people count and the breathing rate, which the decay fit doesn't need.
public struct TransientMassBalanceFit: Codable, Equatable, Hashable, Sendable {
    public var ratePerHour: Double
    public var rateRange: ClosedRange<Double>
    public var rangeIsOpen: Bool
    /// The air that comes in, L/s: the rate times the room's volume.
    public var litersPerSecond: Double
    public var backgroundPPM: Double
    public var backgroundOnBound: Bool
    public var startPPM: Double
    public var rootMeanSquarePPM: Double
    public var rSquared: Double
    public var points: Int
    /// The breathing the fit found, L/s per person, within `perPersonRange`.
    public var perPersonLitersPerSecond: Double
    public var perPersonRange: ClosedRange<Double>
    /// The breathing sat on an end of its range, so the people count or the activity may not be what was said.
    public var breathingOnBound: Bool
    /// The readings it used, first to last.
    public var stretch: DateInterval

    /// `occupancy` holds from each time on, oldest first; before the first, the first count holds.
    public static func fit(readings: [AirExchangeReading], occupancy: [(from: Date, people: Int)], volumeCubicMeters: Double,
                           perPersonRange: ClosedRange<Double> = PersilyGeneration.adultRange,
                           lowestBackgroundPPM: Double = AirExchangeMethod.lowestBackgroundPPM) -> TransientMassBalanceFit? {
        guard volumeCubicMeters > 0, perPersonRange.lowerBound >= 0 else { return nil }
        let kept = readings.compactMap { reading in reading.ppm.map { (time: reading.time, ppm: $0) } }
        guard let origin = kept.first?.time, let end = kept.last?.time else { return nil }
        let means = AirExchangeBins.means(kept, origin: origin)
        guard means.count >= 5, let lowest = means.map(\.ppm).min() else { return nil }
        let noise = AirExchangeBins.minuteNoisePPM(kept.map(\.ppm))
        let upper = max(lowest + AirExchangeMethod.boundAllowanceInErrors * noise / Double(AirExchangeBins.minimumReadingsPerBin).squareRoot(),
                        lowestBackgroundPPM)
        let bounds = lowestBackgroundPPM...upper
        // ppm an hour that one person adds per L/s of breath: 3,600 s / 1,000 L per m3 / V x 1e6.
        let perLiterPerSecond = 3.6e6 / volumeCubicMeters
        let breathBounds = (perPersonRange.lowerBound * perLiterPerSecond)...(perPersonRange.upperBound * perLiterPerSecond)
        let changes = occupancy.sorted { $0.from < $1.from }.map { (hours: max($0.from.timeIntervalSince(origin) / 3600, 0), people: $0.people) }
        let times = means.map(\.hours)
        let ppm = means.map(\.ppm)

        let rates = FreeBackgroundDecayFit.grid()
        let solved = rates.map { solve(rate: $0, times: times, ppm: ppm, changes: changes, bounds: bounds, breath: breathBounds) }
        guard let bestIndex = solved.indices.min(by: { solved[$0].squares < solved[$1].squares }) else { return nil }
        let best = solved[bestIndex]
        // No way of holding the bounds worked at any rate: nothing to say, and nothing that isn't a number for the file.
        guard best.squares.isFinite, best.start.isFinite, best.background.isFinite, best.breath.isFinite else { return nil }
        let range = FreeBackgroundDecayFit.profileRange(rates: rates, squares: solved.map(\.squares), best: bestIndex, points: ppm.count)
        let rate = rates[bestIndex]
        let mean: Double = ppm.reduce(0, +) / Double(ppm.count)
        var total = 0.0
        for value in ppm { total += (value - mean) * (value - mean) }
        let neighbours = solved[max(bestIndex - 1, 0)...min(bestIndex + 1, rates.count - 1)]
        let breathCounts = perPersonRange.lowerBound < perPersonRange.upperBound && changes.contains { $0.people > 0 }
        return TransientMassBalanceFit(
            ratePerHour: rate,
            rateRange: range.range,
            rangeIsOpen: range.open,
            litersPerSecond: rate * volumeCubicMeters / 3.6,
            backgroundPPM: best.background,
            backgroundOnBound: neighbours.contains { $0.backgroundHeld },
            startPPM: best.start,
            rootMeanSquarePPM: (best.squares / Double(ppm.count)).squareRoot(),
            rSquared: total > 0 ? 1 - best.squares / total : 0,
            points: ppm.count,
            perPersonLitersPerSecond: best.breath / perLiterPerSecond,
            perPersonRange: perPersonRange,
            breathingOnBound: breathCounts && neighbours.contains { $0.breathHeld },
            stretch: DateInterval(start: origin, end: end))
    }

    /// For one rate the curve is start x e^(-rate t) + background x (1 - e^(-rate t)) + breath x what one ppm an
    /// hour per person would add (the exact step solution between changes, from nothing). All three are a straight
    /// line in the readings, so they are solved exactly, the background and the breath held within their bounds:
    /// the error is a bowl, so the best within the bounds is the best of the free solution and of every way of
    /// holding one or both on a bound.
    private static func solve(rate: Double, times: [Double], ppm: [Double], changes: [(hours: Double, people: Int)],
                              bounds: ClosedRange<Double>, breath: ClosedRange<Double>)
        -> (start: Double, background: Double, breath: Double, squares: Double, backgroundHeld: Bool, breathHeld: Bool) {
        func people(at hours: Double) -> Int { changes.last { $0.hours <= hours }?.people ?? changes.first?.people ?? 0 }
        // What one ppm an hour per person adds at each time, stepping through every change and every time in order.
        var level = 0.0
        var now = 0.0
        let stops = Set(changes.map(\.hours).filter { $0 > 0 }).union(times).sorted()
        var wanted = Set(times)
        var byTime: [Double: Double] = [:]
        for stop in stops {
            let source = Double(people(at: now))
            let decay = exp(-rate * (stop - now))
            level = level * decay + source / rate * (1 - decay)
            now = stop
            if wanted.remove(stop) != nil { byTime[stop] = level }
        }
        let count = times.count
        var columns: [[Double]] = [[Double](repeating: 0, count: count), [Double](repeating: 0, count: count), [Double](repeating: 0, count: count)]
        for index in 0..<count {
            let x: Double = exp(-rate * times[index])
            columns[0][index] = x
            columns[1][index] = 1 - x
            columns[2][index] = byTime[times[index]] ?? 0
        }
        // Each way: which of background (1) and breath (2) are held, and at what.
        var tries: [(held: [Int: Double], backgroundHeld: Bool, breathHeld: Bool)] = [([:], false, false)]
        for b in [bounds.lowerBound, bounds.upperBound] { tries.append(([1: b], true, false)) }
        for g in [breath.lowerBound, breath.upperBound] { tries.append(([2: g], false, true)) }
        for b in [bounds.lowerBound, bounds.upperBound] {
            for g in [breath.lowerBound, breath.upperBound] { tries.append(([1: b, 2: g], true, true)) }
        }
        var best: (start: Double, background: Double, breath: Double, squares: Double, backgroundHeld: Bool, breathHeld: Bool)?
        for attempt in tries {
            guard let values = leastSquares(columns: columns, ppm: ppm, held: attempt.held) else { continue }
            let background: Double = values[1], breathing: Double = values[2]
            guard background >= bounds.lowerBound - 1e-9, background <= bounds.upperBound + 1e-9,
                  breathing >= breath.lowerBound - 1e-9, breathing <= breath.upperBound + 1e-9 else { continue }
            var squares = 0.0
            for index in 0..<count {
                let model: Double = values[0] * columns[0][index] + background * columns[1][index] + breathing * columns[2][index]
                let miss: Double = ppm[index] - model
                squares += miss * miss
            }
            if best == nil || squares < best!.squares - 1e-9 {
                best = (values[0], background, breathing, squares, attempt.backgroundHeld, attempt.breathHeld)
            }
        }
        return best ?? (ppm.first ?? 0, bounds.upperBound, breath.lowerBound, .infinity, true, true)
    }

    /// The least-squares values of the three columns with some held at given values, nil when the free ones
    /// can't be told apart.
    private static func leastSquares(columns: [[Double]], ppm: [Double], held: [Int: Double]) -> [Double]? {
        let free = (0..<3).filter { held[$0] == nil }
        var target = ppm
        for (column, value) in held {
            for index in target.indices { target[index] -= value * columns[column][index] }
        }
        let size = free.count
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: size), count: size)
        var right = [Double](repeating: 0, count: size)
        for (row, first) in free.enumerated() {
            for (column, second) in free.enumerated() {
                var sum = 0.0
                for index in target.indices { sum += columns[first][index] * columns[second][index] }
                matrix[row][column] = sum
            }
            var sum = 0.0
            for index in target.indices { sum += columns[first][index] * target[index] }
            right[row] = sum
        }
        guard let solution = solveLinear(matrix, right) else { return nil }
        var values = [0.0, 0.0, 0.0]
        for (row, column) in free.enumerated() { values[column] = solution[row] }
        for (column, value) in held { values[column] = value }
        return values
    }

    /// Gaussian elimination with partial pivoting, for up to three unknowns.
    private static func solveLinear(_ matrix: [[Double]], _ right: [Double]) -> [Double]? {
        var a = matrix
        var b = right
        let size = b.count
        for column in 0..<size {
            guard let pivot = (column..<size).max(by: { abs(a[$0][column]) < abs(a[$1][column]) }), abs(a[pivot][column]) > 1e-12 else { return nil }
            a.swapAt(column, pivot)
            b.swapAt(column, pivot)
            for row in (column + 1)..<max(size, column + 1) where row < size {
                let factor: Double = a[row][column] / a[column][column]
                for inner in column..<size { a[row][inner] -= factor * a[column][inner] }
                b[row] -= factor * b[column]
            }
        }
        var solution = [Double](repeating: 0, count: size)
        for row in stride(from: size - 1, through: 0, by: -1) {
            var sum: Double = b[row]
            for inner in (row + 1)..<max(size, row + 1) where inner < size { sum -= a[row][inner] * solution[inner] }
            solution[row] = sum / a[row][row]
        }
        return solution
    }
}
