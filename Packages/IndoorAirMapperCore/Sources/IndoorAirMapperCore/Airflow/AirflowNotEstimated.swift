import simd

/// Where the estimate has nothing to say, so the picture says so instead of going silent: a light mark on the
/// floor where the field's influences cancel, or where a large closed body hides the place from every supply
/// (air tends to collect behind large obstacles). It does not claim the air there is still; it may be mixed.
enum AirflowNotEstimated {
    /// Nil without usable geometry. Uses the same grid as the direction arrows, sampled at the middle of the
    /// room's height, and only places inside the room's walls and outside furniture.
    static func marks(field: AirflowField, supplies: [SIMD3<Float>]) -> [CodableVector3]? {
        guard let space = field.space else { return nil }
        let minimum = space.bounds.minimum
        let maximum = space.bounds.maximum
        let height = (minimum.y + maximum.y) / 2
        var marks: [CodableVector3] = []
        for x in AirflowDirectionGrid.positions(from: minimum.x, to: maximum.x) {
            for z in AirflowDirectionGrid.positions(from: minimum.z, to: maximum.z) {
                let sample = SIMD3<Float>(x, height, z)
                guard space.isUsable(sample), space.isInsideWalls(sample) else { continue }
                let isStagnant = field.direction(at: sample) == nil
                let isHidden = !supplies.isEmpty && supplies.allSatisfy { space.isHiddenByClosedBody(sample, from: $0) }
                guard isStagnant || isHidden else { continue }
                marks.append(CodableVector3(x: x, y: minimum.y + AirflowConstants.notEstimatedMarkHeightMeters, z: z))
            }
        }
        return marks
    }
}
