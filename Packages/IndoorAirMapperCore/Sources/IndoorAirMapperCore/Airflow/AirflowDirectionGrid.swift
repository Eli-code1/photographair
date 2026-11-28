import simd

/// The room-wide direction layer of the More detail level: short arrows on a coarse grid across the room at
/// the middle of its height, each pointing the way the estimated air moves there. They all have the same
/// length, so the layer shows where air goes without pretending to know how fast.
enum AirflowDirectionGrid {
    /// Nil without usable geometry, since then there is no room to lay the grid in. No arrow is placed where the
    /// field is stagnant, or where the arrow would start or end inside furniture or outside the room's walls, or
    /// cross a surface.
    static func arrows(field: AirflowField) -> [AirflowGridArrow]? {
        guard let space = field.space else { return nil }
        let minimum = space.bounds.minimum
        let maximum = space.bounds.maximum
        let height = (minimum.y + maximum.y) / 2
        let length = AirflowConstants.directionArrowLengthMeters
        var arrows: [AirflowGridArrow] = []
        for x in positions(from: minimum.x, to: maximum.x) {
            for z in positions(from: minimum.z, to: maximum.z) {
                let origin = SIMD3<Float>(x, height, z)
                guard let direction = field.direction(at: origin) else { continue }
                let tip = origin + direction * length
                guard space.isUsable(tip), space.isInsideWalls(origin), space.isInsideWalls(tip),
                      space.trace(from: origin, to: tip) == .clear
                else { continue }
                arrows.append(AirflowGridArrow(origin: CodableVector3(origin), direction: CodableVector3(direction)))
            }
        }
        return arrows
    }

    /// Evenly spaced positions across one axis of the room, centered so the margins at both walls are equal. Task 143
    /// (store audit pass 12): at most `maximumDirectionGridPerAxis`, spread wider in a room saved larger than that (a
    /// corrupt file), so its layer can't hang or fill the memory.
    static func positions(from lower: Float, to upper: Float) -> [Float] {
        let extent = upper - lower
        guard extent.isFinite, extent > 0 else { return [] }
        let cap = AirflowConstants.maximumDirectionGridPerAxis
        let spacing = max(AirflowConstants.directionGridSpacingMeters, extent / Float(cap))
        let count = min(cap, max(1, Int((extent / spacing).rounded(.down))))
        let margin = (extent - Float(count - 1) * spacing) / 2
        return (0..<count).map { lower + margin + Float($0) * spacing }
    }
}
