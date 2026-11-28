import simd

/// The usable air space of a room as a coarse grid of cell centers (spec §60, §64).
/// Cells outside the room bounds or inside large obstacles are left out.
public struct AirflowGrid: Sendable {
    /// The cell size actually used, clamped to the spec §60 range of 0.25 to 0.50 m.
    public let resolutionMeters: Double
    public let cellCenters: [SIMD3<Float>]
    private let space: AirflowSpace

    /// Nil when the geometry encloses no volume, the resolution is not a positive finite number,
    /// or the grid would be unreasonably large (corrupt geometry).
    public init?(geometry: RoomGeometry, resolutionMeters: Double) {
        guard resolutionMeters.isFinite, resolutionMeters > 0, let space = AirflowSpace(geometry: geometry) else { return nil }
        let range = AirflowConstants.gridResolutionRangeMeters
        let resolution = min(max(resolutionMeters, range.lowerBound), range.upperBound)
        let step = Float(resolution)
        let extent = space.bounds.maximum - space.bounds.minimum
        let counts = (extent / step - AirflowConstants.gridCellCountSlack).rounded(.up)
        let cellCount = Double(counts.x) * Double(counts.y) * Double(counts.z)
        // Task 143: each axis on its own too, so a flat sliver of a huge room can't reach `Int` with an endless count.
        let limit = Float(AirflowConstants.maximumGridCellCount)
        guard cellCount <= Double(AirflowConstants.maximumGridCellCount), SpatialMath.isFinite(counts),
              counts.max() <= limit, counts.min() >= 0 else {
            AppLog.airflow.error("Airflow grid skipped: \(cellCount, privacy: .public) cells exceeds the limit")
            return nil
        }

        var centers: [SIMD3<Float>] = []
        centers.reserveCapacity(Int(cellCount))
        for i in 0..<Int(counts.x) {
            for j in 0..<Int(counts.y) {
                for k in 0..<Int(counts.z) {
                    let center = space.bounds.minimum + (SIMD3<Float>(Float(i), Float(j), Float(k)) + 0.5) * step
                    if space.isUsable(center) { centers.append(center) }
                }
            }
        }
        self.resolutionMeters = resolution
        self.cellCenters = centers
        self.space = space
    }

    public func isUsable(_ point: SIMD3<Float>) -> Bool {
        space.isUsable(point)
    }
}
