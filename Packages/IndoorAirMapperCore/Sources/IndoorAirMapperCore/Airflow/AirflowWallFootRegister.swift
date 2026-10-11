import simd

/// Task 68: a floor register at the foot of a wall (a baseboard register; task 65's near-floor rule) does not
/// blow straight up the wall. Its air leaves upward and then bends into the room, toward the middle of the floor
/// and away from the wall. Without this its fan was a flat sheet rising along the wall a few centimeters away
/// (review C, "Mom").
enum AirflowWallFootRegister {
    private static let up = SIMD3<Float>(0, 1, 0)

    /// The level unit direction the register's air bends toward: the wall's side toward the room and the way to
    /// the middle of the floor in equal parts. Nil for anything that is not a supply whose only throw rises and
    /// whose center is within `wallFootWallDistanceMeters` of a wall and `wallFootFloorDistanceMeters` of the floor.
    static func intoRoom(for vent: HVACAnnotation, space: AirflowSpace) -> SIMD3<Float>? {
        let throwsOfVent = AirflowVents.dischargeDirections(for: vent)
        guard VentDischargeDirections.directions(for: vent).isEmpty, throwsOfVent.count == 1,
              throwsOfVent[0].y > AirflowConstants.ceilingFacingMinimum
        else { return nil }
        let position = vent.transform.position
        guard SpatialMath.isFinite(position),
              position.y - space.bounds.minimum.y <= AirflowConstants.wallFootFloorDistanceMeters,
              let wall = space.nearestWallFoot(from: position),
              wall.distance <= AirflowConstants.wallFootWallDistanceMeters,
              let away = wall.towardPoint
        else { return nil }
        var toMiddle = space.floorMiddle.flatMap { AirflowVents.unit(SIMD3($0.x - position.x, 0, $0.y - position.z)) } ?? .zero
        let awayFromWall = SIMD3<Float>(away.x, 0, away.y)
        // The middle can lie along the wall or even behind its line in an L shaped room; only the part of the
        // way there that does not lead back to the wall counts.
        let back = simd_dot(toMiddle, awayFromWall)
        if back < 0 { toMiddle -= back * awayFromWall }
        return AirflowVents.unit(awayFromWall + (AirflowVents.unit(toMiddle) ?? .zero))
    }

    /// The axis of the register's air once it has bent: `wallFootLeanDegrees` off the vertical, into the room.
    static func axis(into: SIMD3<Float>) -> SIMD3<Float> {
        let lean = AirflowConstants.wallFootLeanDegrees * .pi / 180
        return cos(lean) * up + sin(lean) * into
    }

    /// The register's fan with each line bending from its own upward start into the room. A line that opens to
    /// one side of the fan bends as far to that side of `into`, so the fan spreads out over the floor too.
    static func bent(_ seeds: [AirflowPathwaySeed], into: SIMD3<Float>) -> [AirflowPathwaySeed] {
        let lean = AirflowConstants.wallFootLeanDegrees * .pi / 180
        let across = AirflowVents.unit(simd_cross(up, into)) ?? SIMD3<Float>(1, 0, 0)
        return seeds.map { seed in
            // How far the line opens off the vertical, signed by its side across `into`.
            let level = seed.direction - simd_dot(seed.direction, up) * up
            let side = min(max(simd_dot(level, across), -1), 1)
            let turned = simd_normalize(sqrt(max(0, 1 - side * side)) * into + side * across)
            var copy = seed
            copy.bend = AirflowPathwayBend(start: seed.direction, end: cos(lean) * up + sin(lean) * turned, overMeters: AirflowConstants.wallFootBendMeters)
            return copy
        }
    }
}

/// A line that turns from its start direction to its end direction, evenly over its first `overMeters`, and
/// keeps the end direction after that.
struct AirflowPathwayBend: Equatable, Sendable {
    var start: SIMD3<Float>
    var end: SIMD3<Float>
    var overMeters: Float

    func direction(afterMeters travelled: Float) -> SIMD3<Float> {
        let share = overMeters > 0 ? min(max(travelled / overMeters, 0), 1) : 1
        return AirflowVents.unit(start + (end - start) * share) ?? end
    }
}
