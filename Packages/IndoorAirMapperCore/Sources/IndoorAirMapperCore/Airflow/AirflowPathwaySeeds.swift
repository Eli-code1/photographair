import Foundation
import simd

/// Where one pathway starts: a point on the vent's face and the direction it leaves in.
struct AirflowPathwaySeed: Equatable, Sendable {
    var hvacID: UUID
    var facePoint: SIMD3<Float>
    /// Unit length. A direction only, never a speed.
    var direction: SIMD3<Float>
    /// Which throw of its vent the seed belongs to: 0 for a one-direction fan, 0...3 for a four-way diffuser.
    var throwIndex = 0
}

/// Seeds for the pathway bundles of the Normal and More detail levels, taken only from what the vent
/// annotation says: its type, measured size, direction, discharge pattern, and surface (spec §40, §41).
enum AirflowPathwaySeeds {
    private static let down = SIMD3<Float>(0, -1, 0)

    /// Pathways in one supply's bundle: one per `ventFaceAreaPerPathwaySquareMeters` of face, within the bounds.
    /// A vent whose size was not measured gets the minimum, since its face area is not known.
    static func pathwayCount(for vent: HVACAnnotation) -> Int {
        guard let area = faceArea(of: vent) else { return AirflowConstants.pathwaysPerVentMinimum }
        let count = Int((area / AirflowConstants.ventFaceAreaPerPathwaySquareMeters).rounded())
        return min(max(count, AirflowConstants.pathwaysPerVentMinimum), AirflowConstants.pathwaysPerVentMaximum)
    }

    /// The bundle of one supply. Empty for anything that is not a supply.
    static func supplySeeds(for vent: HVACAnnotation) -> [AirflowPathwaySeed] {
        guard vent.type == .supply else { return [] }
        let face = AirflowVentFace(vent)
        let count = pathwayCount(for: vent)
        let halfAngle = { (degrees: Float) in degrees * .pi / 180 }
        let chosen = VentDischargeDirections.directions(for: vent)
        if !chosen.isEmpty {
            // A vent that blows to two sides shares its bundle between them, so each side gets its own fan and the
            // vent as a whole shows no more than one throw would.
            let perThrow = Int((Double(count) / Double(chosen.count)).rounded(.up))
            return chosen.enumerated().flatMap { throwIndex, direction in
                fan(face, around: direction, count: perThrow, halfAngle: halfAngle(AirflowConstants.fanHalfAngleDegrees))
                    .map { seed in
                        var numbered = seed
                        numbered.throwIndex = throwIndex
                        return numbered
                    }
            }
        }
        switch vent.dischargePattern {
        case .fourWay:
            return fourWay(face, vent: vent, count: count)
        case .downward:
            return fan(face, around: down, count: count, halfAngle: halfAngle(AirflowConstants.fanHalfAngleDegrees))
        case .linear:
            // A one-way slot with no chosen direction faces where its surface faces (spec §40).
            return fan(face, around: face.normal, count: count, halfAngle: halfAngle(AirflowConstants.fanHalfAngleDegrees))
        case .custom, .unknown:
            // Nothing says how this vent spreads its air, so it gets only a small bundle along its surface.
            return fan(face, around: face.normal, count: AirflowConstants.pathwaysPerVentMinimum, halfAngle: halfAngle(AirflowConstants.unknownPatternHalfAngleDegrees))
        }
    }

    /// At most `limit` items, picked at even spacing through the list. The list is grouped by vent, so every
    /// bundle keeps about the same share of its pathways.
    static func thinnedEvenly<Item>(_ items: [Item], toAtMost limit: Int) -> [Item] {
        guard items.count > limit else { return items }
        guard limit > 0 else { return [] }
        return (0..<limit).map { items[$0 * items.count / limit] }
    }

    private static func faceArea(of vent: HVACAnnotation) -> Double? {
        guard let width = AirflowVentFace.length(vent.widthMeters), let height = AirflowVentFace.length(vent.heightMeters) else { return nil }
        return Double(width) * Double(height)
    }

    // MARK: Bundles

    /// A fan around one direction: seeds on a ring over the face (plus its center when the count is odd), each
    /// tilted away from the direction in proportion to how far out on the face it sits. Opposite ring points tilt
    /// opposite ways, so the fan is symmetric and its mean is the vent's own direction.
    private static func fan(_ face: AirflowVentFace, around direction: SIMD3<Float>, count: Int, halfAngle: Float) -> [AirflowPathwaySeed] {
        let hvacID = face.hvacID
        let ringCount = count.isMultiple(of: 2) ? count : count - 1
        var seeds: [AirflowPathwaySeed] = []
        if !count.isMultiple(of: 2) {
            seeds.append(AirflowPathwaySeed(hvacID: hvacID, facePoint: face.center, direction: direction))
        }
        // The offset that tilts fully: the largest ring offset on a measured face, the unit ring otherwise.
        let scale = face.isMeasured ? face.halfSize / face.halfSize.max() : SIMD2<Float>(1, 1)
        for index in 0..<ringCount {
            let angle = 2 * Float.pi * Float(index) / Float(ringCount)
            let u = cos(angle)
            let v = sin(angle)
            let outward = u * scale.x * face.axes.0 + v * scale.y * face.axes.1
            let weight = simd_length(outward)
            var tilted = direction
            if let radial = AirflowVents.unit(outward - simd_dot(outward, direction) * direction) {
                tilted = simd_normalize(direction + tan(halfAngle * weight) * radial)
            }
            seeds.append(AirflowPathwaySeed(hvacID: hvacID, facePoint: face.point(u, v), direction: tilted))
        }
        return seeds
    }

    /// Each of the four throws gets its share of the bundle, seeded along the face edge it leaves from and
    /// running just below the ceiling plane, fanned sideways along that edge.
    private static func fourWay(_ face: AirflowVentFace, vent: HVACAnnotation, count: Int) -> [AirflowPathwaySeed] {
        let perThrow = Int((Double(count) / 4).rounded(.up))
        let tilt = AirflowConstants.ceilingThrowTiltDegrees * .pi / 180
        let spread = tan(AirflowConstants.fanHalfAngleDegrees * .pi / 180)
        return AirflowVents.dischargeDirections(for: vent).enumerated().flatMap { throwIndex, throwDirection -> [AirflowPathwaySeed] in
            let along = AirflowVents.unit(throwDirection - simd_dot(throwDirection, face.normal) * face.normal) ?? throwDirection
            let lateral = simd_normalize(simd_cross(face.normal, along))
            let leaving = cos(tilt) * along + sin(tilt) * face.normal
            let edge = face.support(along: along)
            let edgeHalfLength = face.support(along: lateral)
            return (0..<perThrow).map { index in
                // -1...1 across the edge, 0 for a single seed.
                let position = perThrow > 1 ? 2 * Float(index) / Float(perThrow - 1) - 1 : 0
                let point = face.center + AirflowConstants.seedFaceFraction * (edge * along + position * edgeHalfLength * lateral)
                let direction = simd_normalize(leaving + position * spread * lateral)
                return AirflowPathwaySeed(hvacID: vent.id, facePoint: point, direction: direction, throwIndex: throwIndex)
            }
        }
    }
}
