import Foundation
import simd

/// Task 47: a slot diffuser is two or three dark lines close together in a ceiling tile, and
/// Vision reports each line as a rectangle of its own. `HVACPartUnion` joins parts that lie in a
/// ROW; this joins long parts that lie SIDE BY SIDE: in one plane, parallel, of the same length
/// within `lengthTolerance`, beside each other along their length, with gaps across under
/// `maximumGapMeters`. They are one rectangle around all of them.
public enum HVACSlotUnion {
    /// A part is a slot when its shorter side is under this share of its longer side.
    public static let maximumSlotRatio: Float = 0.2
    /// The gap between two slots, edge to edge, across their length.
    public static let maximumGapMeters: Float = 0.10
    /// The lengths agree within this share of the longer one, and their middles lie within it
    /// along the length, so the slots lie beside each other and not in a row.
    public static let lengthTolerance: Float = 0.2

    private static let parallelCosine = cos(HVACDetectionConstants.partAxisAngleDegrees * .pi / 180)
    private static let samePlaneCosine = cos(HVACDetectionConstants.mergeNormalAngleDegrees * .pi / 180)

    /// Indices of the parts that are one, each group once; a part alone is a group of one.
    public static func groups(_ parts: [HVACRectanglePart]) -> [[Int]] {
        var root = Array(parts.indices)
        func find(_ index: Int) -> Int {
            var current = index
            while root[current] != current { current = root[current] }
            return current
        }
        for first in parts.indices {
            for second in parts.indices where second > first && lieSideBySide(parts[first], parts[second]) {
                root[find(second)] = find(first)
            }
        }
        var result: [Int: [Int]] = [:]
        for index in parts.indices { result[find(index), default: []].append(index) }
        return result.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// One rectangle around all of `parts`, along the long axis of the longest.
    public static func union(of parts: [HVACRectanglePart]) -> HVACRectanglePart {
        guard let base = parts.max(by: { $0.longSide < $1.longSide }), parts.count > 1 else { return parts[0] }
        let axis = simd_normalize(base.longAxis)
        let normal = simd_normalize(base.normal)
        let across = simd_normalize(simd_cross(normal, axis))
        var alongLow = Float.greatestFiniteMagnitude, alongHigh = -Float.greatestFiniteMagnitude
        var acrossLow = Float.greatestFiniteMagnitude, acrossHigh = -Float.greatestFiniteMagnitude
        var offPlane: Float = 0
        for part in parts {
            let offset = part.center - base.center
            let along = simd_dot(offset, axis), side = simd_dot(offset, across)
            alongLow = min(alongLow, along - part.longSide / 2)
            alongHigh = max(alongHigh, along + part.longSide / 2)
            acrossLow = min(acrossLow, side - part.shortSide / 2)
            acrossHigh = max(acrossHigh, side + part.shortSide / 2)
            offPlane += simd_dot(offset, normal)
        }
        let center = base.center + axis * ((alongLow + alongHigh) / 2) + across * ((acrossLow + acrossHigh) / 2)
            + normal * (offPlane / Float(parts.count))
        let long = alongHigh - alongLow, short = acrossHigh - acrossLow
        // Three slots of a short diffuser can be wider together than long.
        return HVACRectanglePart(
            center: center, normal: base.normal, longAxis: long >= short ? axis : across,
            longSide: max(long, short), shortSide: min(long, short), weight: parts.reduce(0) { $0 + $1.weight }
        )
    }

    static func lieSideBySide(_ a: HVACRectanglePart, _ b: HVACRectanglePart) -> Bool {
        guard simd_length(a.normal) > .ulpOfOne, simd_length(b.normal) > .ulpOfOne,
              simd_length(a.longAxis) > .ulpOfOne, simd_length(b.longAxis) > .ulpOfOne,
              a.longSide > 0, b.longSide > 0,
              a.shortSide / a.longSide < maximumSlotRatio, b.shortSide / b.longSide < maximumSlotRatio else { return false }
        let normal = simd_normalize(a.normal)
        let axis = simd_normalize(a.longAxis)
        guard simd_dot(normal, simd_normalize(b.normal)) >= samePlaneCosine,
              abs(simd_dot(axis, simd_normalize(b.longAxis))) >= parallelCosine else { return false }
        let longer = max(a.longSide, b.longSide)
        guard abs(a.longSide - b.longSide) <= lengthTolerance * longer else { return false }
        let offset = b.center - a.center
        let across = simd_normalize(simd_cross(normal, axis))
        guard abs(simd_dot(offset, normal)) <= HVACDetectionConstants.partOffPlaneToleranceMeters,
              abs(simd_dot(offset, axis)) <= lengthTolerance * longer else { return false }
        let gap = abs(simd_dot(offset, across)) - (a.shortSide + b.shortSide) / 2
        return gap < maximumGapMeters
    }
}
