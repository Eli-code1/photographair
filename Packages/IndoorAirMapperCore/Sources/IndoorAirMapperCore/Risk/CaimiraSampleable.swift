// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

extension Caimira {
    /// A seeded random number source for the Monte Carlo sampling (SplitMix64), so a run can be repeated.
    /// CAiMIRA draws from NumPy's global generator; the streams differ, the distributions are the same.
    public struct SeededGenerator: RandomNumberGenerator, Sendable {
        private var state: UInt64

        public init(seed: UInt64) { state = seed }

        public mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// A number in [0, 1).
        public mutating func uniform() -> Double {
            Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
        }

        /// A number in [low, high).
        public mutating func uniform(low: Double, high: Double) -> Double {
            low + (high - low) * uniform()
        }

        /// A standard normal number, by the Box-Muller transform.
        public mutating func standardNormal() -> Double {
            let u1 = 1 - uniform()
            let u2 = uniform()
            return Foundation.sqrt(-2 * Foundation.log(u1)) * Foundation.cos(2 * Double.pi * u2)
        }

        public mutating func normal(mean: Double, standardDeviation: Double) -> Double {
            mean + standardDeviation * standardNormal()
        }
    }

    /// CAiMIRA's `SampleableDistribution` (caimira.calculator.models.monte_carlo.sampleable).
    public protocol SampleableDistribution: Sendable {
        func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double]
    }

    /// CAiMIRA's `Normal`.
    public struct Normal: SampleableDistribution, Sendable {
        public var mean: Double
        public var standardDeviation: Double

        public init(mean: Double, standardDeviation: Double) {
            self.mean = mean
            self.standardDeviation = standardDeviation
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            (0..<size).map { _ in generator.normal(mean: mean, standardDeviation: standardDeviation) }
        }
    }

    /// CAiMIRA's `Uniform`.
    public struct Uniform: SampleableDistribution, Sendable {
        public var low: Double
        public var high: Double

        public init(low: Double, high: Double) {
            self.low = low
            self.high = high
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            (0..<size).map { _ in generator.uniform(low: low, high: high) }
        }
    }

    /// CAiMIRA's `LogNormal`: the mean and spread are those of the underlying normal of the natural log.
    public struct LogNormal: SampleableDistribution, Sendable {
        public var meanGaussian: Double
        public var standardDeviationGaussian: Double

        public init(meanGaussian: Double, standardDeviationGaussian: Double) {
            self.meanGaussian = meanGaussian
            self.standardDeviationGaussian = standardDeviationGaussian
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            (0..<size).map { _ in Foundation.exp(generator.normal(mean: meanGaussian, standardDeviation: standardDeviationGaussian)) }
        }
    }

    /// CAiMIRA's `Custom`: a smooth curve sampled by rejection. `maxFunction` sits a little above the curve's
    /// maximum.
    public struct Custom: SampleableDistribution, Sendable {
        public var bounds: (low: Double, high: Double)
        public var function: @Sendable (Double) -> Double
        public var maxFunction: Double

        public init(bounds: (low: Double, high: Double), function: @escaping @Sendable (Double) -> Double, maxFunction: Double) {
            self.bounds = bounds
            self.function = function
            self.maxFunction = maxFunction
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            Caimira.rejectionSamples(size, bounds: bounds, function: function, maxFunction: maxFunction, using: &generator)
        }
    }

    /// CAiMIRA's `LogCustom`: the curve is over the base 10 log of the variable.
    public struct LogCustom: SampleableDistribution, Sendable {
        public var bounds: (low: Double, high: Double)
        public var function: @Sendable (Double) -> Double
        public var maxFunction: Double

        public init(bounds: (low: Double, high: Double), function: @escaping @Sendable (Double) -> Double, maxFunction: Double) {
            self.bounds = bounds
            self.function = function
            self.maxFunction = maxFunction
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            Caimira.rejectionSamples(size, bounds: bounds, function: function, maxFunction: maxFunction, using: &generator)
                .map { Foundation.pow(10, $0) }
        }
    }

    /// CAiMIRA's `CustomKernel`: a noisy curve given at points, smoothed by a Gaussian kernel of the given
    /// bandwidth (sklearn's KernelDensity): a point is drawn by its weight, then a normal of the bandwidth is
    /// added.
    public struct CustomKernel: SampleableDistribution, Sendable {
        public var variable: [Double]
        public var frequencies: [Double]
        public var kernelBandwidth: Double

        public init(variable: [Double], frequencies: [Double], kernelBandwidth: Double) {
            self.variable = variable
            self.frequencies = frequencies
            self.kernelBandwidth = kernelBandwidth
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            Caimira.kernelSamples(size, variable: variable, frequencies: frequencies, bandwidth: kernelBandwidth, using: &generator)
        }
    }

    /// CAiMIRA's `LogCustomKernel`: the same over the base 10 log of the variable.
    public struct LogCustomKernel: SampleableDistribution, Sendable {
        public var logVariable: [Double]
        public var frequencies: [Double]
        public var kernelBandwidth: Double

        public init(logVariable: [Double], frequencies: [Double], kernelBandwidth: Double) {
            self.logVariable = logVariable
            self.frequencies = frequencies
            self.kernelBandwidth = kernelBandwidth
        }

        public func generateSamples(_ size: Int, using generator: inout SeededGenerator) -> [Double] {
            Caimira.kernelSamples(size, variable: logVariable, frequencies: frequencies, bandwidth: kernelBandwidth, using: &generator)
                .map { Foundation.pow(10, $0) }
        }
    }

    /// A parameter of a Monte Carlo model: a fixed number (or numbers), or a distribution to sample
    /// (CAiMIRA's `_VectorisedFloatOrSampleable`).
    public enum Sampleable: Sendable {
        case value(VectorisedFloat)
        case distribution(any SampleableDistribution)

        /// `MCModelBase._to_vectorized_form`: the samples, or the value as it is.
        public func samples(_ size: Int, using generator: inout SeededGenerator) -> VectorisedFloat {
            switch self {
            case .value(let value): return value
            case .distribution(let distribution): return VectorisedFloat(distribution.generateSamples(size, using: &generator))
            }
        }
    }

    static func rejectionSamples(_ size: Int, bounds: (low: Double, high: Double), function: (Double) -> Double,
                                 maxFunction: Double, using generator: inout SeededGenerator) -> [Double] {
        var samples: [Double] = []
        samples.reserveCapacity(size)
        while samples.count < size {
            let height = generator.uniform(low: 0, high: maxFunction)
            let x = generator.uniform(low: bounds.low, high: bounds.high)
            if height <= function(x) { samples.append(x) }
        }
        return samples
    }

    static func kernelSamples(_ size: Int, variable: [Double], frequencies: [Double], bandwidth: Double,
                              using generator: inout SeededGenerator) -> [Double] {
        var cumulative: [Double] = []
        cumulative.reserveCapacity(frequencies.count)
        var running = 0.0
        for weight in frequencies {
            running += weight
            cumulative.append(running)
        }
        let total = running
        return (0..<size).map { _ in
            let target = generator.uniform() * total
            // np.searchsorted: the first point whose cumulative weight reaches the target.
            var low = 0
            var high = cumulative.count
            while low < high {
                let mid = (low + high) / 2
                if cumulative[mid] < target { low = mid + 1 } else { high = mid }
            }
            let index = min(low, variable.count - 1)
            return generator.normal(mean: variable[index], standardDeviation: bandwidth)
        }
    }
}
