import simd

/// Task 50: away from the fans the picture does not guess. It says once, near the middle of the free floor, that
/// the room air is mixed and the app does not know which way it goes, and it keeps direction arrows to where a
/// fan reaches.
enum AirflowRoomAirMixed {
    /// The grid point on free floor nearest to the middle of the room, seen from above, at the label's height.
    /// Free: inside the walls, nothing over the floor spot (a table top counts), the label not inside furniture,
    /// and away from every vent's picture (task 50, point 7): outside every return's or exhaust's ring and farther
    /// than `directionGridFanReachMeters` from every fan line, all seen from above. Nil when there is none; the
    /// legend still says it.
    static func labelPosition(in space: AirflowSpace, streamlines: [AirflowStreamline], rings: [AirflowDrawRing]) -> CodableVector3? {
        let fanPoints = streamlines.flatMap(\.points).map { SIMD2($0.x, $0.z) }
        let reach = AirflowConstants.directionGridFanReachMeters
        func isAwayFromTheVents(_ spot: SIMD2<Float>) -> Bool {
            rings.allSatisfy { simd_distance(spot, SIMD2($0.center.x, $0.center.z)) > $0.radiusMeters }
                && fanPoints.allSatisfy { simd_distance_squared(spot, $0) > reach * reach }
        }
        let minimum = space.bounds.minimum
        let maximum = space.bounds.maximum
        let middle = SIMD2((minimum.x + maximum.x) / 2, (minimum.z + maximum.z) / 2)
        let height = min(minimum.y + AirflowConstants.roomAirMixedLabelHeightMeters, (minimum.y + maximum.y) / 2)
        var best: (point: SIMD3<Float>, distance: Float)?
        for x in AirflowDirectionGrid.positions(from: minimum.x, to: maximum.x) {
            for z in AirflowDirectionGrid.positions(from: minimum.z, to: maximum.z) {
                let label = SIMD3<Float>(x, height, z)
                let floor = SIMD3<Float>(x, minimum.y + AirflowConstants.notEstimatedMarkHeightMeters, z)
                guard space.isInsideWalls(label), space.isUsable(label), space.isUsable(floor), space.obstacles(covering: floor).isEmpty,
                      isAwayFromTheVents(SIMD2(x, z))
                else { continue }
                let distance = simd_distance(SIMD2(x, z), middle)
                if distance < (best?.distance ?? .infinity) { best = (label, distance) }
            }
        }
        return best.map { CodableVector3($0.point) }
    }

    /// The arrows within `directionGridFanReachMeters` of a fan line, seen from above.
    static func nearFans(_ arrows: [AirflowGridArrow], streamlines: [AirflowStreamline]) -> [AirflowGridArrow] {
        let points = streamlines.flatMap(\.points).map { SIMD2($0.x, $0.z) }
        let reach = AirflowConstants.directionGridFanReachMeters
        return arrows.filter { arrow in
            let origin = SIMD2(arrow.origin.x, arrow.origin.z)
            return points.contains { simd_distance_squared($0, origin) <= reach * reach }
        }
    }
}
