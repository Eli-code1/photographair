import Foundation
import simd

/// A rectangle as a part: its center, its plane, the direction of its longer side, and its sides.
public struct HVACRectanglePart: Equatable, Sendable {
    public var center: SIMD3<Float>
    public var normal: SIMD3<Float>
    /// Unit length, in the plane, along the longer side.
    public var longAxis: SIMD3<Float>
    public var longSide: Float
    public var shortSide: Float
    /// How many sightings stand behind it.
    public var weight: Int

    public init(center: SIMD3<Float>, normal: SIMD3<Float>, longAxis: SIMD3<Float>, longSide: Float, shortSide: Float, weight: Int) {
        self.center = center
        self.normal = normal
        self.longAxis = longAxis
        self.longSide = longSide
        self.shortSide = shortSide
        self.weight = weight
    }
}

/// Task 40: parts that belong together. The groups of slats of one register lie in a row, in one
/// plane, with the same height and small gaps. Rectangles that lie in one line in one plane, whose
/// shorter sides agree within `partShortSideRatioLimit` and whose gaps are under
/// `partMaximumGapMeters`, are one rectangle with the size of their union. A part that lies inside
/// another has a negative gap and joins it too.
public enum HVACPartUnion {
    private static let parallelCosine = cos(HVACDetectionConstants.partAxisAngleDegrees * .pi / 180)
    private static let samePlaneCosine = cos(HVACDetectionConstants.mergeNormalAngleDegrees * .pi / 180)

    /// Indices of the parts that are one, each group once; a part alone is a group of one.
    /// `canJoin` is asked for each pair that lies in a row: false keeps that pair apart.
    public static func groups(_ parts: [HVACRectanglePart], canJoin: (Int, Int) -> Bool = { _, _ in true }) -> [[Int]] {
        var root = Array(parts.indices)
        func find(_ index: Int) -> Int {
            var current = index
            while root[current] != current { current = root[current] }
            return current
        }
        for first in parts.indices {
            for second in parts.indices where second > first && belongTogether(parts[first], parts[second]) && canJoin(first, second) {
                root[find(second)] = find(first)
            }
        }
        var result: [Int: [Int]] = [:]
        for index in parts.indices { result[find(index), default: []].append(index) }
        return result.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// One rectangle around all of `parts`, measured along the long axis of the part seen most often.
    public static func union(of parts: [HVACRectanglePart]) -> HVACRectanglePart {
        guard let base = parts.max(by: { $0.weight < $1.weight }), parts.count > 1 else { return parts[0] }
        let axis = base.longAxis
        let across = simd_normalize(simd_cross(base.normal, axis))
        var low = Float.greatestFiniteMagnitude
        var high = -Float.greatestFiniteMagnitude
        var acrossSum: Float = 0
        var offPlaneSum: Float = 0
        var shortSum: Float = 0
        var weights = 0
        for part in parts {
            let offset = part.center - base.center
            let position = simd_dot(offset, axis)
            let length = extent(of: part, along: axis)
            low = min(low, position - length / 2)
            high = max(high, position + length / 2)
            let weight = max(part.weight, 1)
            acrossSum += simd_dot(offset, across) * Float(weight)
            offPlaneSum += simd_dot(offset, base.normal) * Float(weight)
            shortSum += part.shortSide * Float(weight)
            weights += weight
        }
        let center = base.center + axis * ((low + high) / 2) + across * (acrossSum / Float(weights)) + base.normal * (offPlaneSum / Float(weights))
        return HVACRectanglePart(
            center: center, normal: base.normal, longAxis: axis,
            longSide: high - low, shortSide: shortSum / Float(weights), weight: parts.reduce(0) { $0 + $1.weight }
        )
    }

    /// Task 55 (review B, I4): two rectangles of one size in a row that overlap along the long axis
    /// by more than `samePartOverlapShare` of the shorter one. For the spots of the tracker that is
    /// one part whose center drifted (ARKit drift of 5 to 10 cm in a long scan), not two parts.
    public static func overlapsMostly(_ a: HVACRectanglePart, _ b: HVACRectanglePart) -> Bool {
        guard simd_length(a.longAxis) > .ulpOfOne else { return false }
        let axis = simd_normalize(a.longAxis)
        let lengthB = extent(of: b, along: axis)
        let overlap = (a.longSide + lengthB) / 2 - abs(simd_dot(b.center - a.center, axis))
        return overlap > HVACDetectionConstants.samePartOverlapShare * min(a.longSide, lengthB)
    }

    static func belongTogether(_ a: HVACRectanglePart, _ b: HVACRectanglePart) -> Bool {
        guard simd_length(a.normal) > .ulpOfOne, simd_length(b.normal) > .ulpOfOne,
              simd_length(a.longAxis) > .ulpOfOne, simd_length(b.longAxis) > .ulpOfOne,
              a.shortSide > 0, b.shortSide > 0 else { return false }
        let normalA = simd_normalize(a.normal)
        guard simd_dot(normalA, simd_normalize(b.normal)) >= samePlaneCosine,
              abs(simd_dot(simd_normalize(a.longAxis), simd_normalize(b.longAxis))) >= parallelCosine else { return false }
        let ratio = max(a.shortSide, b.shortSide) / min(a.shortSide, b.shortSide)
        guard ratio <= HVACDetectionConstants.partShortSideRatioLimit else { return false }
        let axis = simd_normalize(a.longAxis)
        let across = simd_normalize(simd_cross(normalA, axis))
        let offset = b.center - a.center
        // In one plane, and in one line: the centers do not lie beside each other.
        guard abs(simd_dot(offset, normalA)) <= HVACDetectionConstants.partOffPlaneToleranceMeters,
              abs(simd_dot(offset, across)) <= HVACDetectionConstants.partAcrossToleranceShare * min(a.shortSide, b.shortSide) else { return false }
        let gap = abs(simd_dot(offset, axis)) - (a.longSide + extent(of: b, along: axis)) / 2
        return gap < HVACDetectionConstants.partMaximumGapMeters
    }

    /// How long a part is along `axis`: its long side when it lies along it.
    private static func extent(of part: HVACRectanglePart, along axis: SIMD3<Float>) -> Float {
        let cosine = abs(simd_dot(simd_normalize(part.longAxis), axis))
        return part.longSide * cosine + part.shortSide * (1 - cosine * cosine).squareRoot()
    }
}

extension HVACCandidate {
    /// The candidate as a part, nil without a width direction: then nothing says how it lies.
    var asPart: HVACRectanglePart? {
        guard let direction = widthDirection?.simd, simd_length(direction) > .ulpOfOne, simd_length(normal.simd) > .ulpOfOne else { return nil }
        let widthAxis = simd_normalize(direction)
        let heightAxis = simd_normalize(simd_cross(simd_normalize(normal.simd), widthAxis))
        let widthIsLonger = widthMeters >= heightMeters
        return HVACRectanglePart(
            center: center.simd, normal: normal.simd, longAxis: widthIsLonger ? widthAxis : heightAxis,
            longSide: max(widthMeters, heightMeters), shortSide: min(widthMeters, heightMeters), weight: observationCount
        )
    }

    /// The candidate made the size of `union`, with its width along the union's long axis.
    func taking(_ union: HVACRectanglePart) -> HVACCandidate {
        var copy = self
        copy.center = CodableVector3(union.center)
        copy.widthMeters = union.longSide
        copy.heightMeters = union.shortSide
        copy.widthDirection = CodableVector3(union.longAxis)
        // Task 55 (review B, minor 7): its own sightings. A register seen as two halves was not
        // seen twice as often.
        return copy
    }
}
