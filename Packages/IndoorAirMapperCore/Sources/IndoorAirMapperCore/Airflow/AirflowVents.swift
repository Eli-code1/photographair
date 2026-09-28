import Foundation
import simd

/// Turns annotated vents into the directions the qualitative field uses (spec §41, §58, §62, §63).
enum AirflowVents {
    private static let down = SIMD3<Float>(0, -1, 0)
    private static let up = SIMD3<Float>(0, 1, 0)

    /// Nil for missing, non-finite, or zero length vectors, so a bad value falls back instead of producing NaN.
    static func unit(_ vector: SIMD3<Float>?) -> SIMD3<Float>? {
        guard let vector, SpatialMath.isFinite(vector) else { return nil }
        let length = simd_length(vector)
        guard length > AirflowConstants.degenerateLength else { return nil }
        return vector / length
    }

    /// Where a supply sends air. A user-chosen direction wins, then the discharge pattern (spec §41). The chosen
    /// direction comes through `VentDischargeDirections`, so a vent set to blow to two sides throws both ways.
    /// Empty for anything that is not a supply.
    static func dischargeDirections(for vent: HVACAnnotation) -> [SIMD3<Float>] {
        guard vent.type == .supply else { return [] }
        let chosen = VentDischargeDirections.directions(for: vent)
        if !chosen.isEmpty { return chosen }
        switch vent.dischargePattern {
        case .downward:
            return [down]
        case .fourWay:
            return fourWayDirections(for: vent)
        case .linear, .custom, .unknown:
            // The surface normal only says which way the vent faces (spec §40). It is the best available guess
            // when the user has not chosen a direction, and straight down suits the common ceiling vent otherwise.
            return [unit(vent.surfaceNormal?.simd) ?? down]
        }
    }

    /// The four throws of a four-way diffuser, along the vent's local +X, -X, +Y, -Y, just below the ceiling.
    /// The vent's local X axis is flattened onto the horizontal plane first, and the second pair is taken at a right
    /// angle to it about world up. For a ceiling vent posed like a RoomPlan surface (local Z facing down into the room)
    /// this is exactly local +-X and +-Y. For any other pose it still gives four readable throws along the ceiling.
    private static func fourWayDirections(for vent: HVACAnnotation) -> [SIMD3<Float>] {
        let columns = vent.transform.simdMatrix.columns
        let localX = SIMD3<Float>(columns.0.x, columns.0.y, columns.0.z)
        let localY = SIMD3<Float>(columns.1.x, columns.1.y, columns.1.z)
        func horizontal(_ axis: SIMD3<Float>) -> SIMD3<Float>? { unit(SIMD3(axis.x, 0, axis.z)) }
        let first = horizontal(localX) ?? horizontal(localY) ?? SIMD3<Float>(1, 0, 0)
        let second = simd_normalize(simd_cross(up, first))
        let tilt = AirflowConstants.ceilingThrowTiltDegrees * .pi / 180
        return [first, -first, second, -second].map { cos(tilt) * $0 + sin(tilt) * down }
    }

    /// The direction from a return or exhaust into the room. Falls back to down, the usual ceiling grille.
    static func intoRoomDirection(for vent: HVACAnnotation) -> SIMD3<Float> {
        unit(vent.surfaceNormal?.simd) ?? down
    }

    static func isSink(_ vent: HVACAnnotation) -> Bool {
        vent.type == .returnAir || vent.type == .exhaust
    }

    /// How far a return or exhaust pulls: one grille width, the larger measured side, at least the minimum.
    static func sinkReach(of vent: HVACAnnotation) -> Float {
        let sides = [vent.widthMeters, vent.heightMeters].compactMap(AirflowVentFace.length)
        return max(sides.max() ?? 0, AirflowConstants.minimumSinkReachMeters)
    }

    /// Level 0 arrows (spec §58): one per supply throw starting at the vent, and short arrows into each return or
    /// exhaust from one grille width out. Unknown vents get none, since their role is not known.
    static func arrows(for vent: HVACAnnotation) -> [AirflowArrow] {
        let position = vent.transform.position
        switch vent.type {
        case .supply:
            return dischargeDirections(for: vent).map {
                AirflowArrow(hvacID: vent.id, kind: .supplyDischarge, origin: CodableVector3(position), direction: CodableVector3($0))
            }
        case .returnAir, .exhaust:
            return intakeArrows(for: vent)
        case .unknown:
            return []
        }
    }

    /// A small funnel of arrows into a return or exhaust: they start one grille width out on the room side, where
    /// its pull is still noticeable, and end just short of the grille. Nothing is drawn farther out, because a
    /// return does not visibly draw air from across the room.
    private static func intakeArrows(for vent: HVACAnnotation) -> [AirflowArrow] {
        let face = AirflowVentFace(vent)
        let reach = sinkReach(of: vent)
        let kind: AirflowArrowKind = vent.type == .exhaust ? .exhaustIntake : .returnIntake
        let lean = AirflowConstants.intakeArrowSpreadDegrees * .pi / 180
        let around = max(AirflowConstants.intakeArrowCount - 1, 0)
        let offsets: [SIMD3<Float>] = [face.normal] + (0..<around).map { index in
            let azimuth = 2 * Float.pi * Float(index) / Float(around)
            return cos(lean) * face.normal + sin(lean) * (cos(azimuth) * face.axes.0 + sin(azimuth) * face.axes.1)
        }
        return offsets.prefix(AirflowConstants.intakeArrowCount).map { offset in
            AirflowArrow(
                hvacID: vent.id,
                kind: kind,
                origin: CodableVector3(face.center + offset * reach),
                direction: CodableVector3(-offset),
                lengthMeters: reach * AirflowConstants.intakeArrowLengthShare
            )
        }
    }
}
