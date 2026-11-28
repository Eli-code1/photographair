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
    /// Task 68: set for the fan of a floor register at the foot of a wall, whose lines bend into the room.
    var bend: AirflowPathwayBend?
    /// Task 74: true for the jet of a four-way or slot diffuser in a ceiling, which runs level along the ceiling
    /// from the start (the Coanda effect) and turns down the wall it meets.
    var ridesCeiling = false
}

/// Task 50: every supply's air is drawn as a fan of lines that leaves its face along each of its throws and opens
/// by the spread of a jet, taken only from what the vent annotation says: its type, measured size, direction,
/// discharge pattern, and surface (spec §40, §41). The throws themselves come from `AirflowVents`, so the arrows,
/// the field, and the fan agree. Task 74: the one exception is a ceiling four-way or slot diffuser, whose arrows
/// dip ten degrees while its lines run level, pressed to the ceiling.
enum AirflowPathwaySeeds {
    private static let up = SIMD3<Float>(0, 1, 0)

    /// Pathways in one supply's fan: one per `ventFaceAreaPerPathwaySquareMeters` of face, within the bounds.
    /// A vent whose size was not measured gets the minimum, since its face area is not known.
    static func pathwayCount(for vent: HVACAnnotation) -> Int {
        guard let area = faceArea(of: vent) else { return AirflowConstants.pathwaysPerVentMinimum }
        // Task 143 (store audit pass 12): limited before it becomes a whole number, so a vent saved with a size no vent
        // has (a corrupt file, an endless area) gets the most pathways instead of stopping the app.
        let share = min(area / AirflowConstants.ventFaceAreaPerPathwaySquareMeters, Double(AirflowConstants.pathwaysPerVentMaximum))
        guard share.isFinite else { return AirflowConstants.pathwaysPerVentMaximum }
        let count = Int(share.rounded())
        return min(max(count, AirflowConstants.pathwaysPerVentMinimum), AirflowConstants.pathwaysPerVentMaximum)
    }

    /// The fan of one supply, `perThrow` lines per throw when given (one per throw at the Less detail level),
    /// otherwise its share of `pathwayCount`. Empty for anything that is not a supply.
    static func supplySeeds(for vent: HVACAnnotation, perThrow: Int? = nil) -> [AirflowPathwaySeed] {
        guard vent.type == .supply else { return [] }
        let face = AirflowVentFace(vent)
        let throwsOfVent = AirflowVents.dischargeDirections(for: vent)
        guard !throwsOfVent.isEmpty else { return [] }
        let isUnknown = VentDischargeDirections.directions(for: vent).isEmpty && [.unknown, .custom].contains(vent.dischargePattern)
        // Nothing says how an unknown vent spreads its air, so it gets only a small fan along its surface.
        let count = isUnknown ? AirflowConstants.pathwaysPerVentMinimum : pathwayCount(for: vent)
        let halfAngle = (isUnknown ? AirflowConstants.unknownPatternHalfAngleDegrees : AirflowConstants.fanHalfAngleDegrees) * .pi / 180
        let lines = perThrow ?? Int((Double(count) / Double(throwsOfVent.count)).rounded(.up))
        let clings = AirflowVents.clingsToCeiling(vent)
        return throwsOfVent.enumerated().flatMap { throwIndex, throwDirection in
            let direction = clings ? (AirflowVents.unit(SIMD3(throwDirection.x, 0, throwDirection.z)) ?? throwDirection) : throwDirection
            return fan(face, around: direction, count: max(lines, 1), halfAngle: halfAngle, throwIndex: throwIndex, ridesCeiling: clings)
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

    /// The axis a fan opens along: sideways and level for a throw that runs mostly level (a wall register, air along
    /// a ceiling), so the fan stays at its height; the face's width otherwise (a floor register rising).
    static func lateral(of direction: SIMD3<Float>, face: AirflowVentFace) -> SIMD3<Float> {
        if abs(direction.y) < AirflowConstants.levelThrowMaximumRise, let level = AirflowVents.unit(simd_cross(up, direction)) {
            return level
        }
        for axis in [face.axes.0, face.axes.1, SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1)] {
            if let across = AirflowVents.unit(axis - simd_dot(axis, direction) * direction) { return across }
        }
        return SIMD3<Float>(1, 0, 0)
    }

    /// `count` lines opening evenly from `-halfAngle` to `halfAngle` about the throw, in the plane of the throw and
    /// its lateral axis, seeded side by side across the face and at the face's edge the throw leaves from.
    private static func fan(_ face: AirflowVentFace, around direction: SIMD3<Float>, count: Int, halfAngle: Float, throwIndex: Int, ridesCeiling: Bool) -> [AirflowPathwaySeed] {
        let side = lateral(of: direction, face: face)
        func inFace(_ vector: SIMD3<Float>) -> SIMD3<Float>? { AirflowVents.unit(vector - simd_dot(vector, face.normal) * face.normal) }
        let along = inFace(direction)
        let across = inFace(side)
        let edge = along.map { face.support(along: $0) * $0 } ?? .zero
        let width = across.map { face.support(along: $0) * $0 } ?? .zero
        return (0..<count).map { index in
            // -1...1 across the fan, 0 for a single line.
            let position: Float = count > 1 ? 2 * Float(index) / Float(count - 1) - 1 : 0
            let angle = position * halfAngle
            let leaving = simd_normalize(cos(angle) * direction + sin(angle) * side)
            let point = face.center + AirflowConstants.seedFaceFraction * (edge + position * width)
            return AirflowPathwaySeed(hvacID: face.hvacID, facePoint: point, direction: leaving, throwIndex: throwIndex, ridesCeiling: ridesCeiling)
        }
    }
}
