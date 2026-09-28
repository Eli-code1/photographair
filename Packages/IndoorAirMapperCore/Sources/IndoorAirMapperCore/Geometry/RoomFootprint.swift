import Foundation
import simd

/// The smallest rectangle around a room's outline seen from above, turned with the room. The
/// smallest one always has a side along an edge of the outline's convex hull, so only those
/// directions are tried. For a rectangular room that is the direction of its walls.
enum RoomFootprint {
    /// `width` is the side that runs closer to the world X axis, `length` the other one, so a room
    /// along the axes keeps width along X and length along Z. Nil for fewer than three distinct
    /// points or a flat outline, and for non-finite points.
    static func rectangle(around points: [SIMD3<Float>]) -> (width: Double, length: Double)? {
        guard points.allSatisfy(SpatialMath.isFinite) else { return nil }
        let hull = convexHull(points.map { SIMD2<Double>(Double($0.x), Double($0.z)) })
        guard hull.count >= 3 else { return nil }
        var best: (area: Double, along: Double, across: Double, direction: SIMD2<Double>)?
        for index in hull.indices {
            let edge = hull[(index + 1) % hull.count] - hull[index]
            let edgeLength = simd_length(edge)
            guard edgeLength > 1e-9 else { continue }
            let u = edge / edgeLength
            let v = SIMD2<Double>(-u.y, u.x)
            let alongU = hull.map { simd_dot($0, u) }
            let alongV = hull.map { simd_dot($0, v) }
            guard let minU = alongU.min(), let maxU = alongU.max(), let minV = alongV.min(), let maxV = alongV.max() else { continue }
            let along = maxU - minU
            let across = maxV - minV
            // A tiny margin, so rounding never picks a slightly skewed edge over the wall direction.
            if best.map({ along * across < $0.area - 1e-9 }) ?? true {
                best = (along * across, along, across, u)
            }
        }
        guard let best, best.area > 1e-9 else { return nil }
        let uIsCloserToX = abs(best.direction.x) >= abs(best.direction.y)
        return uIsCloserToX ? (best.along, best.across) : (best.across, best.along)
    }

    /// Andrew's monotone chain, counter-clockwise, without repeated or collinear points.
    private static func convexHull(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        func half(_ ordered: [SIMD2<Double>]) -> [SIMD2<Double>] {
            var chain: [SIMD2<Double>] = []
            for point in ordered {
                while chain.count >= 2, cross(chain[chain.count - 2], chain[chain.count - 1], point) <= 1e-12 {
                    chain.removeLast()
                }
                chain.append(point)
            }
            return chain
        }
        let lower = half(sorted)
        let upper = half(sorted.reversed())
        return Array(lower.dropLast() + upper.dropLast())
    }
}
