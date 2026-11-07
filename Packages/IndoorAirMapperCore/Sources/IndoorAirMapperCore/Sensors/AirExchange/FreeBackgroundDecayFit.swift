import Foundation

/// The fall of the CO2 in an empty room read on its own terms: C(t) = B + (C0 - B) e^(-rate t), with the
/// background B left free (the Robert Koch Institute's three-parameter decay fit, Laussmann and Helm 2011,
/// which agreed with SF6 tracer gas within about 2 percent). B is what the room trades air with: outdoor air
/// when the house airs out, house air when it's closed.
///
/// How it's fitted (the research report's suggestion, not from a paper): for one rate, the curve is a straight
/// line in B and the starting excess, solved exactly. So the rate is scanned on a fine grid from 0.02 to 10 an
/// hour, the best kept, and the error at every rate (with B and the excess at their best for it) gives the range.
public struct FreeBackgroundDecayFit: Codable, Equatable, Hashable, Sendable {
    /// Air changes an hour: how fast the room trades air with its surroundings.
    public var ratePerHour: Double
    /// The rates whose error is close to the best (a 95 percent profile range).
    public var rateRange: ClosedRange<Double>
    /// The range reaches an end of the grid, so the readings don't close it on that side.
    public var rangeIsOpen: Bool
    /// The level the fall heads for, in ppm.
    public var backgroundPPM: Double
    /// How far above the background the fit's first time stands, in ppm.
    public var startExcessPPM: Double
    public var backgroundBounds: ClosedRange<Double>
    /// The best background sat on a bound: the readings would have it beyond, so it isn't settled.
    public var backgroundOnBound: Bool
    /// Root mean square of the fit's misses, in ppm, over the points fitted (five-minute means).
    public var rootMeanSquarePPM: Double
    public var rSquared: Double
    public var points: Int
    /// The lag-one correlation of the five-minute residuals, bias corrected and held to 0 to 0.9 (fix round 2): how
    /// much the range was widened for noise that carries from one mean to the next. Nil in fits made before it.
    public var residualCorrelation: Double?

    static let slowestRate = 0.02
    static let fastestRate = 10.0
    /// About 0.3 percent from one rate to the next: much finer than any range a real fall gives.
    static let gridSteps = 2_000
    /// Within this many ppm of a bound counts as on it.
    static let onBoundPPM = 0.5

    /// Nil with fewer than four points, or when the times don't spread. `widensForCorrelation` false fits as if the
    /// means were independent (for the study that shows why it is on).
    public static func fit(hours: [Double], ppm: [Double], backgroundBounds: ClosedRange<Double>, widensForCorrelation: Bool = true) -> FreeBackgroundDecayFit? {
        guard hours.count == ppm.count, hours.count >= 4, let first = hours.first, let last = hours.last, last > first else { return nil }
        let times = hours.map { $0 - first }
        let rates = grid()
        let solved = rates.map { solve(rate: $0, hours: times, ppm: ppm, bounds: backgroundBounds) }
        guard let bestIndex = solved.indices.min(by: { solved[$0].squares < solved[$1].squares }) else { return nil }
        let best = solved[bestIndex]
        let count = Double(ppm.count)
        let mean: Double = ppm.reduce(0, +) / count
        var total = 0.0
        for value in ppm { total += (value - mean) * (value - mean) }
        // Noise that carries from one mean to the next counts for fewer independent means than there are (an
        // effective count, Bayley and Hammersley 1946; Zwiers and von Storch 1995), so the range widens by it.
        var residuals = [Double](repeating: 0, count: ppm.count)
        for index in ppm.indices { residuals[index] = ppm[index] - best.background - best.excess * exp(-rates[bestIndex] * times[index]) }
        let correlation: Double = widensForCorrelation ? correctedCorrelation(rho: lagOneCorrelation(residuals: residuals, hours: times), points: ppm.count) : 0
        let range = profileRange(rates: rates, squares: solved.map(\.squares), best: bestIndex, points: ppm.count, correlation: correlation)
        // On a bound when the best rate, or a rate next to it on the grid, needed its background held: the grid
        // can leave the very best a hair inside the bound.
        let onBound: Bool = solved[max(bestIndex - 1, 0)...min(bestIndex + 1, rates.count - 1)].contains { $0.held }
        return FreeBackgroundDecayFit(
            ratePerHour: rates[bestIndex],
            rateRange: range.range,
            rangeIsOpen: range.open,
            backgroundPPM: best.background,
            startExcessPPM: best.excess,
            backgroundBounds: backgroundBounds,
            backgroundOnBound: onBound || best.background - backgroundBounds.lowerBound <= onBoundPPM || backgroundBounds.upperBound - best.background <= onBoundPPM,
            rootMeanSquarePPM: (best.squares / count).squareRoot(),
            rSquared: total > 0 ? 1 - best.squares / total : 0,
            points: ppm.count,
            residualCorrelation: correlation)
    }

    static func grid() -> [Double] {
        let low = log(slowestRate), high = log(fastestRate)
        return (0...gridSteps).map { exp(low + (high - low) * Double($0) / Double(gridSteps)) }
    }

    /// The best background and excess for one rate, the background held within its bounds. For a fixed
    /// background the best excess is a plain projection, and the error is a bowl in the background, so a best
    /// background outside the bounds is best at the nearer bound.
    static func solve(rate: Double, hours: [Double], ppm: [Double], bounds: ClosedRange<Double>) -> (background: Double, excess: Double, squares: Double, held: Bool) {
        let count = hours.count
        var x = [Double](repeating: 0, count: count)
        var sumX = 0.0, sumY = 0.0
        for index in 0..<count {
            x[index] = exp(-rate * hours[index])
            sumX += x[index]
            sumY += ppm[index]
        }
        let meanX: Double = sumX / Double(count)
        let meanY: Double = sumY / Double(count)
        var spread = 0.0, together = 0.0, across = 0.0
        for index in 0..<count {
            let dx: Double = x[index] - meanX
            spread += dx * dx
            together += dx * (ppm[index] - meanY)
            across += x[index] * x[index]
        }
        var excess: Double = spread > 1e-12 ? together / spread : 0
        var background: Double = meanY - excess * meanX
        let held: Bool = !bounds.contains(background)
        if held {
            background = min(max(background, bounds.lowerBound), bounds.upperBound)
            var lifted = 0.0
            for index in 0..<count { lifted += x[index] * (ppm[index] - background) }
            excess = across > 0 ? lifted / across : 0
        }
        var squares = 0.0
        for index in 0..<count {
            let miss: Double = ppm[index] - background - excess * x[index]
            squares += miss * miss
        }
        return (background, excess, squares, held)
    }

    /// The rates whose error is within the 95 percent profile bound of the best: S(rate) at most
    /// S(best) x (1 + f x t^2 / (n - 3)), with t Student's 97.5 percent point (three numbers fitted). With
    /// correlated residuals (rho' from `correctedCorrelation`) f = (1 + rho') / (1 - rho') and t has max(n / f - 3, 1)
    /// degrees of freedom, the effective count; with none, f = 1 and n - 3. The range is the unbroken run of such
    /// rates around the best.
    static func profileRange(rates: [Double], squares: [Double], best: Int, points: Int, correlation: Double = 0) -> (range: ClosedRange<Double>, open: Bool) {
        let freedom = points - 3
        guard freedom >= 1 else { return (rates[0]...rates[rates.count - 1], true) }
        let inflation: Double = (1 + correlation) / (1 - correlation)
        let effective: Double = max(Double(points) / inflation - 3, 1)
        let t = studentT975(degreesOfFreedom: effective)
        let limit = squares[best] * (1 + inflation * t * t / Double(freedom))
        var low = best, high = best
        while low > 0 && squares[low - 1] <= limit { low -= 1 }
        while high < rates.count - 1 && squares[high + 1] <= limit { high += 1 }
        return (rates[low]...rates[high], low == 0 || high == rates.count - 1)
    }

    /// The lag-one correlation of residuals in time order, sum(e_i e_(i+1)) / sum(e_i^2), counting only pairs of
    /// neighbouring five-minute means (a gap starts a new run).
    static func lagOneCorrelation(residuals: [Double], hours: [Double]) -> Double {
        var together = 0.0, across = 0.0
        for index in residuals.indices {
            across += residuals[index] * residuals[index]
            guard index + 1 < residuals.count else { continue }
            let apart: Double = hours[index + 1] - hours[index]
            if apart <= 1.5 * AirExchangeBins.binMinutes / 60 { together += residuals[index] * residuals[index + 1] }
        }
        return across > 0 ? together / across : 0
    }

    /// The correlation's small-sample bias (low by about (1 + 3 rho) / n) corrected, then held to 0 to 0.9: never
    /// narrower than independent means, never widened without limit.
    static func correctedCorrelation(rho: Double, points: Int) -> Double {
        guard points > 0 else { return 0 }
        return min(max(rho + (1 + 3 * rho) / Double(points), 0), 0.9)
    }

    /// Student's t at 97.5 percent at 1 to 10 degrees of freedom, from the t distribution's own integral (the
    /// textbook values at whole numbers, with the halves and quarters where it changes fastest). Task b86, the
    /// re-review's M1: the expansion below reads low under about 5 (9.7 for 12.7 at one, 3.16 for 3.18 at three),
    /// and the effective count often lands there when the noise carries.
    static let studentT975Table: [(freedom: Double, t: Double)] = [
        (1, 12.7062), (1.25, 8.0280), (1.5, 6.0167), (1.75, 4.9488), (2, 4.3027), (2.5, 3.5747), (3, 3.1824),
        (3.5, 2.9401), (4, 2.7764), (5, 2.5706), (6, 2.4469), (8, 2.3060), (10, 2.2281),
    ]

    /// Student's t at 97.5 percent. Up to 10 degrees of freedom from the table, between its rows on a straight line
    /// in log t against 1 / v (within 0.4 percent of the exact value; never below one degree of freedom); above 10
    /// by the Cornish and Fisher expansion around the normal point (within 0.001 there).
    static func studentT975(degreesOfFreedom freedom: Double) -> Double {
        let table = studentT975Table
        let v: Double = max(freedom, table[0].freedom)
        if let last = table.last, v <= last.freedom {
            for (low, high) in zip(table, table.dropFirst()) where v <= high.freedom {
                let share: Double = (1 / v - 1 / low.freedom) / (1 / high.freedom - 1 / low.freedom)
                return exp(log(low.t) + share * (log(high.t) - log(low.t)))
            }
        }
        let z = 1.959963985
        let z3 = z * z * z, z5 = z3 * z * z, z7 = z5 * z * z
        return z + (z3 + z) / (4 * v) + (5 * z5 + 16 * z3 + 3 * z) / (96 * v * v)
            + (3 * z7 + 19 * z5 + 17 * z3 - 15 * z) / (384 * v * v * v)
    }
}
