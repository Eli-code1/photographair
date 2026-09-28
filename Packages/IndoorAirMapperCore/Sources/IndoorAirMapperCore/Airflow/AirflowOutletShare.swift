import Foundation
import simd

/// A return or exhaust that general drift can carry air to.
struct AirflowOutlet: Sendable {
    let id: UUID
    let position: SIMD3<Float>
    /// Its share of the room's pathways, relative to the other outlets. Never a flow rate.
    let weight: Double
}

/// How the pathways of a supply are shared between the room's returns and exhausts. The air that comes into a
/// room leaves by all of them, so a nearer outlet does not take everything: every outlet gets its share, by size
/// when every outlet has a measured size, equally otherwise.
enum AirflowOutletShare {
    static func outlets(of hvac: [HVACAnnotation]) -> [AirflowOutlet] {
        let sinks = hvac.filter(AirflowVents.isSink)
        let areas = sinks.map { vent -> Double? in
            guard let width = AirflowVentFace.length(vent.widthMeters), let height = AirflowVentFace.length(vent.heightMeters) else { return nil }
            return Double(width) * Double(height)
        }
        let bySize = !areas.contains { $0 == nil }
        return zip(sinks, areas).map { vent, area in
            AirflowOutlet(id: vent.id, position: vent.transform.position, weight: bySize ? (area ?? 1) : 1)
        }
    }

    /// The outlet each of `count` pathways heads for. At Less every pathway heads for the outlet with the largest
    /// share (the first of equals); otherwise they are dealt out in proportion to the shares, in a fixed order.
    /// Empty targets (nil) when the room has no outlet.
    static func targets(count: Int, outlets: [AirflowOutlet], detail: AirflowDetail) -> [AirflowOutlet?] {
        guard !outlets.isEmpty else { return Array(repeating: nil, count: count) }
        if detail == .less {
            let largest = outlets.indices.reduce(0) { outlets[$1].weight > outlets[$0].weight ? $1 : $0 }
            return Array(repeating: outlets[largest], count: count)
        }
        let total = outlets.reduce(0) { $0 + $1.weight }
        var dealt = Array(repeating: 0.0, count: outlets.count)
        return (0..<count).map { index in
            // The outlet furthest behind its share so far; the first of equals.
            let behind = outlets.indices.map { outlets[$0].weight / total * Double(index + 1) - dealt[$0] }
            let chosen = behind.indices.reduce(0) { behind[$1] > behind[$0] + 1e-9 ? $1 : $0 }
            dealt[chosen] += 1
            return outlets[chosen]
        }
    }

    /// The outlet a pathway ended at, when it reached one: the nearest to its last point.
    static func outlet(reachedBy line: AirflowStreamline, among outlets: [AirflowOutlet]) -> UUID? {
        guard line.termination == .reachedSink, let last = line.points.last?.simd else { return nil }
        return outlets.min { simd_distance($0.position, last) < simd_distance($1.position, last) }?.id
    }
}
