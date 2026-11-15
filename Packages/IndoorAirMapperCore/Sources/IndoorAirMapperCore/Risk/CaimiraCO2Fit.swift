// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// CAiMIRA's `CO2DataModel`, with the arithmetic of `CO2ConcentrationModel`: the same well-mixed mass balance
    /// as the virus, run on CO2, fitted to a measured series. It finds the exhalation rate and the air changes per
    /// hour (one per stretch between `ventilationTransitionTimes`) that best match the readings.
    ///
    /// CAiMIRA divides by the normalization factor and multiplies it back. The port leaves both out: the same
    /// numbers, except at an exhalation rate of exactly zero, where CAiMIRA gets not a number. `fit` keeps that
    /// for the search, which steps onto zero when it extrapolates and must reject the point as SciPy does.
    public struct CO2DataModel: Sendable {
        /// `CO2_atmosphere_concentration` in ppm.
        public static let atmosphereConcentration = 440.44
        /// `CO2_fraction_exhaled`.
        public static let fractionExhaled = 0.042

        public enum FitError: Error, Equatable {
            case readingsDoNotMatchTimes
            case tooFewReadings
            case nobodyInTheRoom
            case needsTwoVentilationTimes
        }

        public struct Fit: Equatable, Sendable {
            /// m3 per hour per person.
            public var exhalationRate: Double
            /// Per hour, one per stretch of ventilation.
            public var airChanges: [Double]
            public var litersPerSecond: [Double]
            /// The ppm the fitted model gives at each reading's time.
            public var predicted: [Double]
            /// CAiMIRA's objective: the square root of the summed squared differences.
            public var misfit: Double
        }

        public let volume: Double
        public let occupancy: IntPiecewiseConstant
        public let ventilationTransitionTimes: [Double]
        public let times: [Double]
        public let concentrations: [Double]
        /// The ppm at time zero when it was measured. CAiMIRA always starts from outdoor air, which a room
        /// that already has people's breath in it isn't; nil is CAiMIRA's own start, number for number.
        public let startConcentration: Double?
        private let stateChangeTimes: [Double]
        private let firstPresence: Double

        public init(volume: Double, occupancy: IntPiecewiseConstant, ventilationTransitionTimes: [Double],
                    times: [Double], concentrations: [Double], startConcentration: Double? = nil) throws {
            guard times.count == concentrations.count else { throw FitError.readingsDoNotMatchTimes }
            guard times.count >= 2 else { throw FitError.tooFewReadings }
            guard ventilationTransitionTimes.count >= 2 else { throw FitError.needsTwoVentilationTimes }
            let present = occupancy.interval()
            // With a measured start, an empty room is just its CO2 falling. CAiMIRA's own start needs someone.
            guard let firstStart = present.boundaries().first?.start ?? (startConcentration == nil ? nil : 0) else {
                throw FitError.nobodyInTheRoom
            }
            self.volume = volume
            self.occupancy = occupancy
            self.ventilationTransitionTimes = ventilationTransitionTimes
            self.times = times
            self.concentrations = concentrations
            self.startConcentration = startConcentration
            firstPresence = firstStart
            var changes = Set<Double>([0])
            changes.formUnion(present.transitionTimes())
            changes.formUnion(ventilationTransitionTimes)
            stateChangeTimes = changes.sorted()
        }

        /// `CO2_concentrations_from_params`: the ppm at every reading's time.
        public func predicted(exhalationRate: Double, airChanges: [Double]) -> [Double] {
            let source = 1e6 * exhalationRate * Self.fractionExhaled
            func airChange(_ time: Double) -> Double {
                if time <= ventilationTransitionTimes[0] { return airChanges[0] }
                for index in airChanges.indices where time <= ventilationTransitionTimes[index + 1] {
                    return airChanges[index]
                }
                return airChanges[airChanges.count - 1]
            }
            // One stretch: an exponential towards its limit, or a straight line when no air moves.
            func step(_ time: Double, from start: Double, at last: Double) -> Double {
                let removal = airChange(time)
                let elapsed = time - last
                let rise = Double(occupancy.value(time)) * source / volume
                if removal == 0 { return start + elapsed * rise }
                let decay = Foundation.exp(-removal * elapsed)
                return (rise / removal + Self.atmosphereConcentration) * (1 - decay) + start * decay
            }
            // CAiMIRA holds the outdoor level until someone arrives; a measured start evolves from time zero.
            let held = startConcentration == nil ? firstPresence : 0
            var atChange = [Double](repeating: startConcentration ?? Self.atmosphereConcentration, count: stateChangeTimes.count)
            for index in stateChangeTimes.indices where stateChangeTimes[index] > held {
                atChange[index] = step(stateChangeTimes[index], from: atChange[index - 1], at: stateChangeTimes[index - 1])
            }
            return times.map { time in
                if time <= held { return startConcentration ?? Self.atmosphereConcentration }
                var low = 0, high = stateChangeTimes.count
                while low < high {
                    let mid = (low + high) / 2
                    if stateChangeTimes[mid] < time { low = mid + 1 } else { high = mid }
                }
                let index = max(low - 1, 0)
                return step(time, from: atChange[index], at: stateChangeTimes[index])
            }
        }

        /// `CO2_fit_params`: starts from ones with SciPy's bounded Powell at `xtol` 1e-3, as CAiMIRA does.
        public func fit() -> Fit {
            let count = ventilationTransitionTimes.count
            func misfit(_ x: [Double]) -> Double {
                if x[0] == 0 { return .nan }
                let curve = predicted(exhalationRate: x[0], airChanges: Array(x[1...]))
                var total = 0.0
                for index in curve.indices {
                    let difference = concentrations[index] - curve[index]
                    total += difference * difference
                }
                return total.squareRoot()
            }
            let best = PowellMinimizer.minimize(misfit, start: [Double](repeating: 1, count: count), xtol: 1e-3)
            let airChanges = Array(best.x[1...])
            return Fit(exhalationRate: best.x[0],
                       airChanges: airChanges,
                       litersPerSecond: airChanges.map { $0 / 3600 * volume * 1000 },
                       predicted: predicted(exhalationRate: best.x[0], airChanges: airChanges),
                       misfit: misfit(best.x))
        }
    }

    /// SciPy's `_minimize_powell` with a lower bound of zero on every value and no upper bound, with its
    /// `_linesearch_powell` and `_minimize_scalar_bounded`, step for step.
    enum PowellMinimizer {
        struct Result { var x: [Double]; var value: Double }
        private struct OutOfCalls: Error {}

        static func minimize(_ function: ([Double]) -> Double, start: [Double], xtol: Double, ftol: Double = 1e-4) -> Result {
            let size = start.count
            let maximumCalls = size * 1000
            var calls = 0
            func counted(_ x: [Double]) throws -> Double {
                if calls >= maximumCalls { throw OutOfCalls() }
                calls += 1
                return function(x)
            }
            var directions = (0..<size).map { row in (0..<size).map { $0 == row ? 1.0 : 0.0 } }
            var x = start
            var value = function(start)
            calls = 1
            var previous = x
            var iterations = 0
            do {
                while true {
                    let startValue = value
                    var biggest = 0
                    var drop = 0.0
                    for index in 0..<size {
                        let before = value
                        (value, x, _) = try lineSearch(counted, at: x, direction: directions[index], tolerance: xtol * 100, value: value)
                        if before - value > drop {
                            drop = before - value
                            biggest = index
                        }
                    }
                    iterations += 1
                    let bound = ftol * (abs(startValue) + abs(value)) + 1e-20
                    if 2 * (startValue - value) <= bound || calls >= maximumCalls || iterations >= maximumCalls { break }
                    if startValue.isNaN && value.isNaN { break }
                    var direction = zip(x, previous).map { $0 - $1 }
                    previous = x
                    let reach = lineBounds(at: x, direction: direction).upper
                    let scale = min(reach, 1)
                    let extrapolated = try counted(zip(x, direction).map { $0 + scale * $1 })
                    if startValue > extrapolated {
                        var t = 2 * (startValue + extrapolated - 2 * value)
                        let first = startValue - value - drop
                        t *= first * first
                        let second = startValue - extrapolated
                        t -= drop * second * second
                        if t < 0 {
                            (value, x, direction) = try lineSearch(counted, at: x, direction: direction, tolerance: xtol * 100, value: value)
                            if direction.contains(where: { $0 != 0 }) {
                                directions[biggest] = directions[size - 1]
                                directions[size - 1] = direction
                            }
                        }
                    }
                }
            } catch {
                // Out of calls: what was found so far stands, as in SciPy.
            }
            return Result(x: x, value: value)
        }

        /// `_line_for_search`: how far along the direction the values stay at or above zero.
        private static func lineBounds(at x: [Double], direction: [Double]) -> (lower: Double, upper: Double) {
            var lower = -Double.infinity, upper = Double.infinity
            for index in x.indices where direction[index] != 0 {
                let toZero = -x[index] / direction[index]
                if direction[index] > 0 { lower = max(lower, toZero) } else { upper = min(upper, toZero) }
            }
            return upper < lower ? (0, 0) : (lower, upper)
        }

        /// `_linesearch_powell`: an infinite end of the line is brought in through the tangent.
        private static func lineSearch(_ function: ([Double]) throws -> Double, at x: [Double], direction: [Double],
                                       tolerance: Double, value: Double) throws -> (Double, [Double], [Double]) {
            guard direction.contains(where: { $0 != 0 }) else { return (value, x, direction) }
            func along(_ step: Double) throws -> Double { try function(zip(x, direction).map { $0 + step * $1 }) }
            let bounds = lineBounds(at: x, direction: direction)
            let step: Double
            let found: Double
            if bounds.lower.isFinite && bounds.upper.isFinite {
                (step, found) = try bounded(along, from: bounds.lower, to: bounds.upper, tolerance: tolerance / 100)
            } else {
                // The values only have a lower bound, so one end is always finite and never both are infinite.
                let (angle, angleValue) = try bounded({ try along(Foundation.tan($0)) }, from: Foundation.atan(bounds.lower),
                                                      to: Foundation.atan(bounds.upper), tolerance: tolerance / 100)
                (step, found) = (Foundation.tan(angle), angleValue)
            }
            let moved = direction.map { $0 * step }
            return (found, zip(x, moved).map { $0 + $1 }, moved)
        }

        /// `_minimize_scalar_bounded`: Brent's method on an interval, up to 500 calls.
        private static func bounded(_ function: (Double) throws -> Double, from lower: Double, to upper: Double,
                                    tolerance: Double) throws -> (x: Double, value: Double) {
            let squareRootEpsilon = (2.2e-16).squareRoot()
            let goldenMean = 0.5 * (3 - 5.0.squareRoot())
            var a = lower, b = upper
            var fulc = a + goldenMean * (b - a)
            var nfc = fulc, xf = fulc
            var rat = 0.0, e = 0.0
            var fx = try function(xf)
            var calls = 1
            var ffulc = fx, fnfc = fx
            var xm = 0.5 * (a + b)
            var tol1 = squareRootEpsilon * abs(xf) + tolerance / 3
            var tol2 = 2 * tol1
            func signOrOne(_ value: Double) -> Double { value > 0 ? 1 : (value < 0 ? -1 : 1) }
            while abs(xf - xm) > tol2 - 0.5 * (b - a) {
                var golden = true
                if abs(e) > tol1 {
                    golden = false
                    var r = (xf - nfc) * (fx - ffulc)
                    var q = (xf - fulc) * (fx - fnfc)
                    var p = (xf - fulc) * q - (xf - nfc) * r
                    q = 2 * (q - r)
                    if q > 0 { p = -p }
                    q = abs(q)
                    r = e
                    e = rat
                    if abs(p) < abs(0.5 * q * r) && p > q * (a - xf) && p < q * (b - xf) {
                        rat = p / q
                        let candidate = xf + rat
                        if candidate - a < tol2 || b - candidate < tol2 {
                            rat = tol1 * signOrOne(xm - xf)
                        }
                    } else {
                        golden = true
                    }
                }
                if golden {
                    e = xf >= xm ? a - xf : b - xf
                    rat = goldenMean * e
                }
                let x = xf + signOrOne(rat) * max(abs(rat), tol1)
                let fu = try function(x)
                calls += 1
                if fu <= fx {
                    if x >= xf { a = xf } else { b = xf }
                    fulc = nfc; ffulc = fnfc
                    nfc = xf; fnfc = fx
                    xf = x; fx = fu
                } else {
                    if x < xf { a = x } else { b = x }
                    if fu <= fnfc || nfc == xf {
                        fulc = nfc; ffulc = fnfc
                        nfc = x; fnfc = fu
                    } else if fu <= ffulc || fulc == xf || fulc == nfc {
                        fulc = x; ffulc = fu
                    }
                }
                xm = 0.5 * (a + b)
                tol1 = squareRootEpsilon * abs(xf) + tolerance / 3
                tol2 = 2 * tol1
                if calls >= 500 { break }
            }
            return (xf, fx)
        }
    }
}
