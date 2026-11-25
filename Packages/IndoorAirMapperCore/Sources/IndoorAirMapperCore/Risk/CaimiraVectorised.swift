// Derived from CAiMIRA 4.19.0, Copyright 2020 CERN, Apache License, Version 2.0 (CAiMIRA-LICENSE.txt in the app).
// Changed: ported from Python to Swift to run on the iPad, with other changes listed in docs/CAIMIRA.md.
import Foundation

/// A Swift port of the long-range part of CAiMIRA, CERN's airborne infection risk model
/// (caimira.calculator.models, version 4.19.0, Apache 2.0). Every type here names the CAiMIRA class it
/// mirrors, so a reader can hold the Python and the Swift side by side. Checked case by case against the real
/// package by the fixtures in Tests/Fixtures/caimira (see docs/CAIMIRA.md). Part 1 (task 84a): the long-range
/// concentration, the dose and the probability of infection, with the Monte Carlo sampling. The CO2 fitting is in
/// CaimiraCO2Fit.swift; the short-range jet is not ported.
public enum Caimira {}

extension Caimira {
    /// What CAiMIRA raises as a ValueError or TypeError when a model is put together wrongly.
    public enum ModelError: Error, Equatable, Sendable {
        /// PiecewiseConstant: transition_times must contain one more element than values.
        case piecewiseLengths
        /// PiecewiseConstant: transition_times must not contain duplicated elements and must be sorted.
        case piecewiseTimesNotSorted
        /// PiecewiseConstant: all values must have the same shape.
        case piecewiseShapes
        /// MultipleExpiration: expirations and weights must contain the same number of elements.
        case expirationWeights
        /// MultipleExpiration: diameters must all be scalars.
        case expirationDiametersNotScalar
        /// SimplePopulation: a constant number needs a presence interval; a varying number needs none.
        case populationPresence
        /// ExposureModel: all infected must be infected with the same virus.
        case differentViruses
        /// ExposureModel: all concentration models must describe the same room.
        case differentRooms
        /// ExposureModel: if the diameter is an array, none of the ventilation parameters or virus decay
        /// constant can be arrays at the same time.
        case diameterAndRemovalBothVectorised
        /// ExposureModel: the exposed number must be an int and presence an Interval.
        case exposedNotStatic
        /// total_probability_rule and reproduction_number with more than one concentration model, or the
        /// total probability rule with a varying infected number: CAiMIRA has not implemented them.
        case notImplemented(String)
    }
}

extension Caimira {
    /// CAiMIRA's `_VectorisedFloat`: one number, or one number per Monte Carlo sample. Arithmetic broadcasts
    /// a single number against many, as NumPy does; two different lengths cannot be combined.
    public struct VectorisedFloat: Equatable, Sendable {
        public var values: [Double]

        public init(_ value: Double) { values = [value] }

        public init(_ values: [Double]) {
            precondition(!values.isEmpty, "a vectorised value needs at least one number")
            self.values = values
        }

        /// True when this is one number, not one per sample (NumPy's `np.isscalar`).
        public var isScalar: Bool { values.count == 1 }
        public var count: Int { values.count }
        /// The one number, when there is one.
        public var scalar: Double? { isScalar ? values[0] : nil }
        /// The average over the samples (`np.array(x).mean()`); the number itself for a scalar.
        public var mean: Double { values.reduce(0, +) / Double(values.count) }

        public subscript(index: Int) -> Double { values[isScalar ? 0 : index] }

        public func map(_ transform: (Double) -> Double) -> VectorisedFloat {
            var result = [Double](repeating: 0, count: values.count)
            values.withUnsafeBufferPointer { source in
                for i in 0..<source.count { result[i] = transform(source[i]) }
            }
            return VectorisedFloat(result)
        }

        /// Element by element, broadcasting a single number against many.
        public static func combine(_ a: VectorisedFloat, _ b: VectorisedFloat, _ transform: (Double, Double) -> Double) -> VectorisedFloat {
            if a.count == b.count {
                return VectorisedFloat(zip(a.values, b.values).map(transform))
            }
            if a.isScalar {
                return VectorisedFloat(b.values.map { transform(a.values[0], $0) })
            }
            if b.isScalar {
                return VectorisedFloat(a.values.map { transform($0, b.values[0]) })
            }
            preconditionFailure("operands could not be broadcast together (\(a.count) and \(b.count))")
        }

        // Plain loops for the four operators: the model runs them on tens of thousands of samples at every
        // state change, and a closure per element is slow in a debug build.
        public static func + (a: VectorisedFloat, b: VectorisedFloat) -> VectorisedFloat {
            if a.isScalar && b.isScalar { return VectorisedFloat(a.values[0] + b.values[0]) }
            let count = Swift.max(a.count, b.count)
            precondition(a.count == count || a.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            precondition(b.count == count || b.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            var result = [Double](repeating: 0, count: count)
            if a.isScalar { let x = a.values[0]; for i in 0..<count { result[i] = x + b.values[i] } }
            else if b.isScalar { let y = b.values[0]; for i in 0..<count { result[i] = a.values[i] + y } }
            else { for i in 0..<count { result[i] = a.values[i] + b.values[i] } }
            return VectorisedFloat(result)
        }
        public static func - (a: VectorisedFloat, b: VectorisedFloat) -> VectorisedFloat {
            if a.isScalar && b.isScalar { return VectorisedFloat(a.values[0] - b.values[0]) }
            let count = Swift.max(a.count, b.count)
            precondition(a.count == count || a.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            precondition(b.count == count || b.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            var result = [Double](repeating: 0, count: count)
            if a.isScalar { let x = a.values[0]; for i in 0..<count { result[i] = x - b.values[i] } }
            else if b.isScalar { let y = b.values[0]; for i in 0..<count { result[i] = a.values[i] - y } }
            else { for i in 0..<count { result[i] = a.values[i] - b.values[i] } }
            return VectorisedFloat(result)
        }
        public static func * (a: VectorisedFloat, b: VectorisedFloat) -> VectorisedFloat {
            if a.isScalar && b.isScalar { return VectorisedFloat(a.values[0] * b.values[0]) }
            let count = Swift.max(a.count, b.count)
            precondition(a.count == count || a.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            precondition(b.count == count || b.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            var result = [Double](repeating: 0, count: count)
            if a.isScalar { let x = a.values[0]; for i in 0..<count { result[i] = x * b.values[i] } }
            else if b.isScalar { let y = b.values[0]; for i in 0..<count { result[i] = a.values[i] * y } }
            else { for i in 0..<count { result[i] = a.values[i] * b.values[i] } }
            return VectorisedFloat(result)
        }
        public static func / (a: VectorisedFloat, b: VectorisedFloat) -> VectorisedFloat {
            if a.isScalar && b.isScalar { return VectorisedFloat(a.values[0] / b.values[0]) }
            let count = Swift.max(a.count, b.count)
            precondition(a.count == count || a.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            precondition(b.count == count || b.isScalar, "operands could not be broadcast together (\(a.count) and \(b.count))")
            var result = [Double](repeating: 0, count: count)
            if a.isScalar { let x = a.values[0]; for i in 0..<count { result[i] = x / b.values[i] } }
            else if b.isScalar { let y = b.values[0]; for i in 0..<count { result[i] = a.values[i] / y } }
            else { for i in 0..<count { result[i] = a.values[i] / b.values[i] } }
            return VectorisedFloat(result)
        }
        public static func + (a: VectorisedFloat, b: Double) -> VectorisedFloat { a.map { $0 + b } }
        public static func - (a: VectorisedFloat, b: Double) -> VectorisedFloat { a.map { $0 - b } }
        public static func * (a: VectorisedFloat, b: Double) -> VectorisedFloat { a.map { $0 * b } }
        public static func / (a: VectorisedFloat, b: Double) -> VectorisedFloat { a.map { $0 / b } }
        public static func + (a: Double, b: VectorisedFloat) -> VectorisedFloat { b.map { a + $0 } }
        public static func - (a: Double, b: VectorisedFloat) -> VectorisedFloat { b.map { a - $0 } }
        public static func * (a: Double, b: VectorisedFloat) -> VectorisedFloat { b.map { a * $0 } }
        public static func / (a: Double, b: VectorisedFloat) -> VectorisedFloat { b.map { a / $0 } }
        public static prefix func - (a: VectorisedFloat) -> VectorisedFloat { a.map { -$0 } }

        public static func exp(_ a: VectorisedFloat) -> VectorisedFloat {
            var result = [Double](repeating: 0, count: a.count)
            for i in 0..<a.count { result[i] = Foundation.exp(a.values[i]) }
            return VectorisedFloat(result)
        }
        public static func log(_ a: VectorisedFloat) -> VectorisedFloat { a.map { Foundation.log($0) } }
        public static func sqrt(_ a: VectorisedFloat) -> VectorisedFloat { a.map { Foundation.sqrt($0) } }
        public static func pow(_ a: VectorisedFloat, _ exponent: Double) -> VectorisedFloat { a.map { Foundation.pow($0, exponent) } }
        public static func maximum(_ a: VectorisedFloat, _ b: VectorisedFloat) -> VectorisedFloat { combine(a, b, Swift.max) }
        public static func minimum(_ a: VectorisedFloat, _ b: VectorisedFloat) -> VectorisedFloat { combine(a, b, Swift.min) }

        /// `np.where(condition, a, b)` with a condition on this value's elements.
        public func replacing(where condition: (Double) -> Bool, with replacement: (Double) -> Double) -> VectorisedFloat {
            map { condition($0) ? replacement($0) : $0 }
        }

        /// True when every element passes.
        public func allSatisfy(_ test: (Double) -> Bool) -> Bool { values.allSatisfy(test) }
    }
}
