import Foundation
import simd

/// Where one pathway starts: a point on the vent's face and the direction it leaves in.
struct AirflowPathwaySeed: Equatable, Sendable {
    var hvacID: UUID
    var facePoint: SIMD3<Float>
    /// Unit length. A direction only, never a speed.
    var direction: SIMD3<Float>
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
        let face = Face(vent)
        let count = pathwayCount(for: vent)
        let halfAngle = { (degrees: Float) in degrees * .pi / 180 }
        if let chosen = AirflowVents.unit(vent.direction?.simd) {
            return fan(face, around: chosen, count: count, halfAngle: halfAngle(AirflowConstants.fanHalfAngleDegrees))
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

    /// Start points of the pathways traced into one return or exhaust: a ring around it on the room side,
    /// as many as its size gives. Empty for anything that is not a return or exhaust.
    static func intakeSeeds(for vent: HVACAnnotation) -> [SIMD3<Float>] {
        guard AirflowVents.isSink(vent) else { return [] }
        let face = Face(vent)
        let count = pathwayCount(for: vent)
        let polar = AirflowConstants.intakeSeedPolarAngleDegrees * .pi / 180
        return (0..<count).map { index in
            let azimuth = 2 * Float.pi * Float(index) / Float(count)
            let sideways = cos(azimuth) * face.axes.0 + sin(azimuth) * face.axes.1
            return face.center + AirflowConstants.intakeSeedRadiusMeters * (cos(polar) * face.normal + sin(polar) * sideways)
        }
    }

    /// At most `limit` items, picked at even spacing through the list. The list is grouped by vent, so every
    /// bundle keeps about the same share of its pathways.
    static func thinnedEvenly<Item>(_ items: [Item], toAtMost limit: Int) -> [Item] {
        guard items.count > limit else { return items }
        guard limit > 0 else { return [] }
        return (0..<limit).map { items[$0 * items.count / limit] }
    }

    // MARK: Face

    /// The vent's face: its center, the unit normal into the room, two unit axes in the face plane, and the
    /// half width and half height along them (zero when not measured, so no face size is invented).
    private struct Face {
        let hvacID: UUID
        let center: SIMD3<Float>
        let normal: SIMD3<Float>
        let axes: (SIMD3<Float>, SIMD3<Float>)
        let halfSize: SIMD2<Float>

        init(_ vent: HVACAnnotation) {
            hvacID = vent.id
            center = vent.transform.position
            let normal = AirflowVents.unit(vent.surfaceNormal?.simd) ?? AirflowPathwaySeeds.down
            self.normal = normal
            // Width runs along the vent's local X for a RoomPlan style pose. When local X is not in the face plane
            // (a pose that is only a translation), the next local axis that is gives the face its orientation.
            let columns = vent.transform.simdMatrix.columns
            let candidates = [columns.0, columns.1, columns.2, SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(0, 0, 1, 0)]
            let inPlane = candidates.lazy.compactMap { column -> SIMD3<Float>? in
                // An axis mostly along the normal says little about how the face is turned.
                guard let axis = AirflowVents.unit(SIMD3<Float>(column.x, column.y, column.z)), abs(simd_dot(axis, normal)) < 0.9 else { return nil }
                return AirflowVents.unit(axis - simd_dot(axis, normal) * normal)
            }.first
            let first = inPlane ?? SIMD3<Float>(1, 0, 0)
            axes = (first, simd_normalize(simd_cross(normal, first)))
            if let width = Self.length(vent.widthMeters), let height = Self.length(vent.heightMeters) {
                halfSize = SIMD2(width, height) / 2
            } else {
                halfSize = .zero
            }
        }

        var isMeasured: Bool { halfSize.max() > 0 }

        /// A point on the face at (u, v) in units of the half size, scaled in by the seed fraction.
        func point(_ u: Float, _ v: Float) -> SIMD3<Float> {
            center + AirflowConstants.seedFaceFraction * (u * halfSize.x * axes.0 + v * halfSize.y * axes.1)
        }

        /// Half extent of the face rectangle along an in-plane unit direction.
        func support(along direction: SIMD3<Float>) -> Float {
            abs(simd_dot(direction, axes.0)) * halfSize.x + abs(simd_dot(direction, axes.1)) * halfSize.y
        }

        static func length(_ value: Double?) -> Float? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return Float(value)
        }
    }

    private static func faceArea(of vent: HVACAnnotation) -> Double? {
        guard let width = Face.length(vent.widthMeters), let height = Face.length(vent.heightMeters) else { return nil }
        return Double(width) * Double(height)
    }

    // MARK: Bundles

    /// A fan around one direction: seeds on a ring over the face (plus its center when the count is odd), each
    /// tilted away from the direction in proportion to how far out on the face it sits. Opposite ring points tilt
    /// opposite ways, so the fan is symmetric and its mean is the vent's own direction.
    private static func fan(_ face: Face, around direction: SIMD3<Float>, count: Int, halfAngle: Float) -> [AirflowPathwaySeed] {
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
    private static func fourWay(_ face: Face, vent: HVACAnnotation, count: Int) -> [AirflowPathwaySeed] {
        let perThrow = Int((Double(count) / 4).rounded(.up))
        let tilt = AirflowConstants.ceilingThrowTiltDegrees * .pi / 180
        let spread = tan(AirflowConstants.fanHalfAngleDegrees * .pi / 180)
        return AirflowVents.dischargeDirections(for: vent).flatMap { throwDirection -> [AirflowPathwaySeed] in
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
                return AirflowPathwaySeed(hvacID: vent.id, facePoint: point, direction: direction)
            }
        }
    }
}
