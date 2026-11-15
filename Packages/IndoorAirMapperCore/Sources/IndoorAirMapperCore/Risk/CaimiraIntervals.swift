// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// One stretch of time in hours, open at the start and closed at the end: start < t <= end
    /// (CAiMIRA's `BoundaryPair_t`).
    public struct Bounds: Equatable, Hashable, Sendable {
        public var start: Double
        public var end: Double

        public init(_ start: Double, _ end: Double) {
            self.start = start
            self.end = end
        }
    }

    /// CAiMIRA's `Interval`: the times at which a thing happens (a window is open, a person is in the room).
    public protocol Interval: Sendable {
        func boundaries() -> [Bounds]
    }

    /// CAiMIRA's `SpecificInterval`: a list of (start, stop) hours.
    public struct SpecificInterval: Interval, Equatable, Sendable {
        public var presentTimes: [Bounds]

        public init(_ presentTimes: [Bounds]) { self.presentTimes = presentTimes }

        public init(_ pairs: [(Double, Double)]) { presentTimes = pairs.map { Bounds($0.0, $0.1) } }

        public func boundaries() -> [Bounds] { presentTimes }
    }

    /// CAiMIRA's `PeriodicInterval`: every `period` minutes, for `duration` minutes, from `start` hours until
    /// the end of the day. A duration at or above the period means always on; zero means never.
    public struct PeriodicInterval: Interval, Equatable, Sendable {
        public var period: Double
        public var duration: Double
        public var start: Double

        public init(period: Double, duration: Double, start: Double = 0) {
            self.period = period
            self.duration = duration
            self.start = start
        }

        public func boundaries() -> [Bounds] {
            if period == 0 || duration == 0 { return [] }
            // np.arange(start, 24, period / 60): ceil((24 - start) / step) points, start + k * step.
            let step = period / 60
            let count = Int(((24 - start) / step).rounded(.up))
            return (0..<max(count, 0)).map { k in
                let time = start + Double(k) * step
                return Bounds(time, time + duration / 60)
            }
        }
    }
}

extension Caimira.Interval {
    /// Every start and end (`Interval.transition_times`).
    public func transitionTimes() -> Set<Double> {
        var times = Set<Double>()
        for bounds in boundaries() {
            times.insert(bounds.start)
            times.insert(bounds.end)
        }
        return times
    }

    /// Whether the time falls inside the interval (`Interval.triggered`).
    public func triggered(_ time: Double) -> Bool {
        boundaries().contains { $0.start < time && time <= $0.end }
    }
}

extension Caimira {
    /// CAiMIRA's `PiecewiseConstant`: a value that changes at the transition times (hours) and is constant
    /// between them. Values may be vectorised (one per sample).
    public struct PiecewiseConstant: Equatable, Sendable {
        public var transitionTimes: [Double]
        public var values: [VectorisedFloat]

        public init(transitionTimes: [Double], values: [VectorisedFloat]) throws {
            guard transitionTimes.count == values.count + 1 else { throw ModelError.piecewiseLengths }
            let sortedUnique = Array(Set(transitionTimes)).sorted()
            guard sortedUnique == transitionTimes else { throw ModelError.piecewiseTimesNotSorted }
            if let first = values.first, !values.allSatisfy({ $0.count == first.count }) {
                throw ModelError.piecewiseShapes
            }
            self.transitionTimes = transitionTimes
            self.values = values
        }

        public init(transitionTimes: [Double], values: [Double]) throws {
            try self.init(transitionTimes: transitionTimes, values: values.map { VectorisedFloat($0) })
        }

        /// The one value that holds all day: CAiMIRA's `PiecewiseConstant((0, 24), (value,))`.
        public static func constant(_ value: Double) -> PiecewiseConstant {
            try! PiecewiseConstant(transitionTimes: [0, 24], values: [value])
        }

        /// The value at a time: the first value before the first transition, the last after the last, and
        /// between t1 < time <= t2 the value of that stretch (`PiecewiseConstant.value`).
        public func value(_ time: Double) -> VectorisedFloat {
            if time <= transitionTimes[0] { return values[0] }
            if time > transitionTimes[transitionTimes.count - 1] { return values[values.count - 1] }
            for index in 0..<values.count where transitionTimes[index] < time && time <= transitionTimes[index + 1] {
                return values[index]
            }
            return values[values.count - 1]
        }

        /// The stretches where the value is not zero (`PiecewiseConstant.interval`). Only for scalar values.
        public func interval() -> SpecificInterval {
            var present: [Bounds] = []
            for index in 0..<values.count where values[index].values.contains(where: { $0 != 0 }) {
                present.append(Bounds(transitionTimes[index], transitionTimes[index + 1]))
            }
            return SpecificInterval(present)
        }

        /// A finer mesh with straight lines between the mesh points (`PiecewiseConstant.refine`): the values
        /// are read at the transition times, the last one repeated at the end, and interpolated.
        public func refine(factor: Int = 10) -> PiecewiseConstant {
            let first = transitionTimes[0]
            let last = transitionTimes[transitionTimes.count - 1]
            let pointCount = (transitionTimes.count - 1) * factor + 1
            // np.linspace(first, last, pointCount)
            let refinedTimes = (0..<pointCount).map { index -> Double in
                index == pointCount - 1 ? last : first + (last - first) * Double(index) / Double(pointCount - 1)
            }
            let knots = values + [values[values.count - 1]]
            var refinedValues: [VectorisedFloat] = []
            for time in refinedTimes.dropLast() {
                // Find the stretch transitionTimes[k] <= time <= transitionTimes[k + 1].
                var k = 0
                while k < transitionTimes.count - 2 && time > transitionTimes[k + 1] { k += 1 }
                let t0 = transitionTimes[k]
                let t1 = transitionTimes[k + 1]
                let fraction = t1 == t0 ? 0 : (time - t0) / (t1 - t0)
                refinedValues.append(knots[k] + (knots[k + 1] - knots[k]) * fraction)
            }
            return try! PiecewiseConstant(transitionTimes: refinedTimes, values: refinedValues)
        }
    }

    /// CAiMIRA's `IntPiecewiseConstant`: a whole number per stretch (people in the room); zero outside the
    /// first and last transition.
    public struct IntPiecewiseConstant: Equatable, Sendable {
        public var transitionTimes: [Double]
        public var values: [Int]

        public init(transitionTimes: [Double], values: [Int]) throws {
            guard transitionTimes.count == values.count + 1 else { throw ModelError.piecewiseLengths }
            let sortedUnique = Array(Set(transitionTimes)).sorted()
            guard sortedUnique == transitionTimes else { throw ModelError.piecewiseTimesNotSorted }
            self.transitionTimes = transitionTimes
            self.values = values
        }

        public func value(_ time: Double) -> Int {
            if time <= transitionTimes[0] || time > transitionTimes[transitionTimes.count - 1] { return 0 }
            for index in 0..<values.count where transitionTimes[index] < time && time <= transitionTimes[index + 1] {
                return values[index]
            }
            return values[values.count - 1]
        }

        /// The stretches with someone in the room.
        public func interval() -> SpecificInterval {
            var present: [Bounds] = []
            for index in 0..<values.count where values[index] != 0 {
                present.append(Bounds(transitionTimes[index], transitionTimes[index + 1]))
            }
            return SpecificInterval(present)
        }
    }
}
