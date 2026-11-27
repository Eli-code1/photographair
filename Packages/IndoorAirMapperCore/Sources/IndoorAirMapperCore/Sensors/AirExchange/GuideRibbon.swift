import Foundation
import simd

/// Task 104, the guide's first version: the strip of chevrons on the floor from the person to the CO2 sensor's spot,
/// as one mesh. Task 119: the camera screen now draws each chevron whole on its own (`GuideChevronTrail`); this mesh
/// stays for the strip's middle line (the big arrow) and its rules. A flat strip along the walking path (`SensorSpotGuide.way`) with its corners rounded, facing up, a
/// little above the floor. Its texture's u counts chevron periods from the path's start (so the chevrons stay put on
/// the floor while the strip's start moves with the person), and v runs 0 to 1 across. The renderer draws one
/// chevron per period and moves the texture's offset, as the dashed outline of the green does (task b96).
public enum GuideRibbon {
    /// The strip's width (low: tune by eye).
    public static let widthMeters: Float = 0.12
    /// One chevron and its gap: one every 30 cm, each about 15 cm long (low: tune by eye).
    public static let periodMeters: Float = 0.30
    public static let chevronMeters: Float = 0.15
    /// Above the real floor (`GuideFloor`). The design says 1 cm; 2 cm as the green on the tops has, so the floor's
    /// live mesh doesn't hide it or make it flicker while real things hide what is behind them (fix round 1 of task
    /// b91).
    /// Task 119 (audit S2): 3 cm, so a live floor reading's noise doesn't sink it under the real floor while real things
    /// hide what is behind them.
    public static let liftMeters: Float = 0.03
    /// The strip starts this far along the path ahead of the person. Task 116: near the feet (build 99 started it
    /// 0.8 m ahead, where a chest-high iPad first sees the floor, so on a short way only a chevron or two was left).
    /// Task 119: 0.25 m (was 0.4): the person's place is the iPad's, held out ahead of the body, and the first chevron
    /// fades in over `GuideChevronTrail.fadeMeters`, so the trail reads from near the feet.
    public static let startAheadMeters: Float = 0.25
    /// Task 116: while this much or more of the way is left ahead of the person, at least this much is drawn (three
    /// chevrons), so the strip never shrinks to a stub before the spot.
    public static let minimumShownMeters: Float = 0.9

    /// Review S2 of task 116: how far along the rounded way (the one the strip is drawn on) the person's nearest point
    /// lies, so the strip's start and end are measured on the path it is drawn along.
    public static func progressMeters(of person: SIMD3<Float>, along points: [SIMD3<Float>]) -> Float {
        SensorSpotWay(points: rounded(points), chevrons: []).progress(of: person).meters
    }

    /// Review S2 and second review m3 of task 116: where the strip starts for a person, measured on the rounded way it
    /// is drawn along (the camera screen uses this).
    public static func stripStartMeters(of person: SIMD3<Float>, along points: [SIMD3<Float>]) -> Float {
        let path = rounded(points)
        let total = zip(path, path.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        // Second review m3: the person's place on the rounded way the strip is drawn along.
        return startMeters(progressMeters: SensorSpotWay(points: path, chevrons: []).progress(of: person).meters, totalMeters: total)
    }

    /// Task 116: where along the rounded path the strip starts for a person `progressMeters` along it: just ahead of
    /// the feet, or earlier so that `minimumShownMeters` stay drawn, never behind the person. The strip always runs on
    /// to the way's end.
    public static func startMeters(progressMeters: Float, totalMeters: Float) -> Float {
        guard progressMeters.isFinite, totalMeters.isFinite else { return 0 }
        return max(0, min(progressMeters + startAheadMeters, max(progressMeters, totalMeters - minimumShownMeters)))
    }

    /// Corners are rounded with up to this radius.
    public static let cornerRadiusMeters: Float = 0.3
    /// About one chevron a second toward the spot.
    public static let speedMetersPerSecond: Float = 0.30
    /// Pieces of each rounded corner.
    static let cornerPieces = 6

    /// The strip along `points` (on the floor, the person's end first) from `fromMeters` along the rounded path to its
    /// end. Nil when less than a centimetre is left. Review M1: `floorY` is the real floor (`GuideFloor.y`), which can
    /// lie a few centimetres over or under the room model's floor the way's points have; the strip lies on it.
    /// Review S7 of task 116: `toMeters` ends it earlier along the rounded path (the faint copy, only in the person's
    /// own space).
    public static func drawing(along points: [SIMD3<Float>], fromMeters: Float, toMeters: Float? = nil, floorY: Float? = nil) -> GuideRibbonDrawing? {
        let realFloor = floorY.flatMap { $0.isFinite ? $0 : nil }
        let path = rounded(points.filter(SpatialMath.isFinite).map { point in realFloor.map { SIMD3(point.x, $0, point.z) } ?? point })
        guard path.count >= 2, fromMeters.isFinite else { return nil }
        var distances: [Float] = [0]
        for (a, b) in zip(path, path.dropFirst()) { distances.append(distances[distances.count - 1] + simd_distance(a, b)) }
        guard toMeters.map({ $0.isFinite }) ?? true else { return nil }
        let total = min(distances[distances.count - 1], toMeters ?? .infinity)
        let start = max(0, fromMeters)
        guard total - start > 0.01 else { return nil }
        // The points from `start` on, the first cut into its segment.
        var kept: [(point: SIMD3<Float>, along: Float)] = []
        for index in 1..<path.count where distances[index] > start {
            if kept.isEmpty {
                let t = (start - distances[index - 1]) / max(distances[index] - distances[index - 1], 1e-6)
                kept.append((path[index - 1] + (path[index] - path[index - 1]) * t, start))
            }
            if distances[index] >= total - 1e-5 {
                // The end, cut into its segment.
                let t = (total - distances[index - 1]) / max(distances[index] - distances[index - 1], 1e-6)
                if total - kept[kept.count - 1].along > 1e-4 { kept.append((path[index - 1] + (path[index] - path[index - 1]) * t, total)) }
                break
            }
            if distances[index] - kept[kept.count - 1].along > 1e-4 { kept.append((path[index], distances[index])) }
        }
        guard kept.count >= 2 else { return nil }
        var drawing = GuideRibbonDrawing(positions: [], textureCoordinates: [], triangles: [], lengthMeters: total - start, startMeters: start)
        let half = widthMeters / 2
        let lift = SIMD3<Float>(0, liftMeters, 0)
        for index in kept.indices {
            let previous = kept[max(index - 1, 0)].point
            let next = kept[min(index + 1, kept.count - 1)].point
            let heading = level(next - previous)
            let left = SIMD3<Float>(heading.z, 0, -heading.x)
            let u = kept[index].along / periodMeters
            drawing.positions.append(kept[index].point + lift + left * half)
            drawing.positions.append(kept[index].point + lift - left * half)
            drawing.textureCoordinates.append(SIMD2(u, 0))
            drawing.textureCoordinates.append(SIMD2(u, 1))
        }
        for step in 0..<UInt32(kept.count - 1) {
            let a = 2 * step
            drawing.addFacingUp(a, a + 1, a + 3)
            drawing.addFacingUp(a, a + 3, a + 2)
        }
        return drawing
    }

    /// Each corner cut back by up to `cornerRadiusMeters` (never more than half a side) and joined by a smooth curve.
    public static func rounded(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard points.count > 2 else { return points }
        var result = [points[0]]
        for index in 1..<(points.count - 1) {
            let previous = points[index - 1], corner = points[index], next = points[index + 1]
            let inLength = simd_distance(previous, corner), outLength = simd_distance(corner, next)
            let cut = min(cornerRadiusMeters, inLength / 2, outLength / 2)
            guard cut > 1e-3 else { result.append(corner); continue }
            let entry = corner + (previous - corner) / inLength * cut
            let exit = corner + (next - corner) / outLength * cut
            for piece in 0...cornerPieces {
                let t = Float(piece) / Float(cornerPieces)
                let point = entry * ((1 - t) * (1 - t)) + corner * (2 * (1 - t) * t) + exit * (t * t)
                if simd_distance(point, result[result.count - 1]) > 1e-4 { result.append(point) }
            }
        }
        result.append(points[points.count - 1])
        return result
    }

    /// The texture's offset along the strip, in chevron periods, `seconds` after it was first drawn: the chevrons
    /// move toward the spot at `speedMetersPerSecond`. Between 0 and 1, so it stays exact in a long visit.
    public static func textureOffset(atSeconds seconds: Double) -> Float {
        guard seconds.isFinite else { return 0 }
        let periods = -seconds * Double(speedMetersPerSecond) / Double(periodMeters)
        let wrapped = periods - periods.rounded(.down)
        return wrapped < 1 ? Float(wrapped) : 0
    }

    private static func level(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        return simd_length(flat) > 1e-9 ? simd_normalize(flat) : SIMD3(1, 0, 0)
    }
}

/// Review M1: the floor the chevron strip lies on. The room model's floor can lie up to about 5 cm over or under the
/// real floor and still pass the scan's check (`ScanAlignmentConstants.floorToleranceMeters`), and while the sensor is
/// placed real things hide what is behind them: a strip 2 cm over the model's floor can lie under the real floor and
/// be hidden. So it lies on the floor the depth sensor found: the scan's own check (`ScanAlignmentResult
/// .floorFoundMeters`, read as the position check reads it), or a live reading straight down while the person walks
/// when it agrees with that. Both are in the scan's numbers; the true floor shift of the visit is added once, by the
/// anchor everything hangs under.
public enum GuideFloor {
    /// A live reading counts this close to the scan's floor (the scan's own tolerance): a rug or a step stays out.
    public static let liveAgreementMeters: Float = Float(ScanAlignmentConstants.floorToleranceMeters)
    /// The scan's found floor counts up to this far from the model's (the true floor shift's own limit of trust).
    public static let largestMeters: Float = Float(TrueFloorShift.largestMeters)

    /// The floor the scan's check found, in the scan's numbers; the model's floor when it found none to trust.
    public static func scanFloorY(modelFloorY: Float, scan: ScanAlignmentResult?) -> Float {
        guard let found = ScanAlignmentRule.floorOfTheScan(scan), found.isFinite, abs(found) <= Double(largestMeters) else {
            return modelFloorY
        }
        return modelFloorY + Float(found)
    }

    /// Review 2, m2: the live reading to keep after a new one. A reading that doesn't agree with the scan's floor (the
    /// ray down met a bed or a desk) leaves the last good one as it was.
    public static func kept(reading: Float, last: Float?, modelFloorY: Float, scan: ScanAlignmentResult?) -> Float? {
        guard reading.isFinite, abs(reading - scanFloorY(modelFloorY: modelFloorY, scan: scan)) <= liveAgreementMeters else { return last }
        return reading
    }

    /// The floor the strip lies on: the live reading when it agrees with the scan's floor, else the scan's floor.
    public static func y(modelFloorY: Float, scan: ScanAlignmentResult?, liveFloorY: Float?) -> Float {
        let scanY = scanFloorY(modelFloorY: modelFloorY, scan: scan)
        if let live = liveFloorY, live.isFinite, abs(live - scanY) <= liveAgreementMeters { return live }
        return scanY
    }
}

/// The chevron strip as one mesh, in the room's scan.
public struct GuideRibbonDrawing: Equatable, Sendable {
    public var positions: [SIMD3<Float>]
    public var textureCoordinates: [SIMD2<Float>]
    /// Three indices into `positions` per triangle, facing up.
    public var triangles: [UInt32]
    /// From where the strip starts to the path's end.
    public var lengthMeters: Float
    /// Where it starts along the rounded path.
    public var startMeters: Float

    /// Task 116: the strip's middle line, from where it starts to the spot (for the big arrow, `CO2GuideTurnCue`).
    public var middleLine: [SIMD3<Float>] {
        stride(from: 0, to: positions.count - 1, by: 2).map { (positions[$0] + positions[$0 + 1]) / 2 }
    }

    mutating func addFacingUp(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let normal = simd_cross(positions[Int(b)] - positions[Int(a)], positions[Int(c)] - positions[Int(a)])
        triangles += normal.y >= 0 ? [a, b, c] : [a, c, b]
    }
}
