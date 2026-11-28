import simd

/// The room's floor outline seen from above (world X and Z), as one or more convex polygons.
///
/// Real RoomPlan scans are often partial: two to four walls that do not close, but a floor rectangle that covers
/// the scanned area. So the floor is the outline when it exists. Only when no floor was captured is the outline
/// estimated as the convex hull of the walls, doors, and windows. The axis aligned bounding box is never used,
/// because RoomPlan rooms are rotated in world space and their bounding box includes space outside the room.
struct PlacementFootprint: Sendable {
    let polygons: [[SIMD2<Float>]]
    let isEstimatedFromWalls: Bool

    /// Nil when the geometry does not describe a floor area at all (for example a single scanned wall).
    init?(geometry: RoomGeometry) {
        let floors = geometry.surfaces
            .filter { $0.kind == .floor }
            .map { $0.worldCorners.map(Self.flatten) }
            .filter { Self.area(of: $0) > Self.minimumArea }
        if !floors.isEmpty {
            polygons = floors
            isEstimatedFromWalls = false
            return
        }
        let shellPoints = geometry.surfaces
            .filter { $0.kind != .floor }
            .flatMap { $0.worldCorners.map(Self.flatten) }
        let hull = Self.convexHull(shellPoints)
        guard Self.area(of: hull) > Self.minimumArea else { return nil }
        polygons = [hull]
        isEstimatedFromWalls = true
    }

    /// Smaller outlines are a sliver of one wall, not a room.
    private static let minimumArea: Float = 0.25

    static func flatten(_ point: SIMD3<Float>) -> SIMD2<Float> {
        SIMD2(point.x, point.z)
    }

    func contains(_ point: SIMD2<Float>) -> Bool {
        polygons.contains { Self.contains(point, polygon: $0) }
    }

    /// Horizontal distance to the outline's edge, or nil when the point is outside. With overlapping floors the
    /// deepest containing polygon counts, so a seam between two floor rectangles is not mistaken for an edge.
    func edgeDistance(_ point: SIMD2<Float>) -> Float? {
        polygons
            .filter { Self.contains(point, polygon: $0) }
            .map { polygon in
                polygon.indices.map { index in
                    Self.segmentDistance(point, polygon[index], polygon[(index + 1) % polygon.count])
                }.min() ?? 0
            }
            .max()
    }

    /// Horizontal distance to every edge of the deepest polygon that contains the point. Empty when outside.
    func edgeDistances(_ point: SIMD2<Float>) -> [Float] {
        let containing = polygons.filter { Self.contains(point, polygon: $0) }
        let perPolygon = containing.map { polygon in
            polygon.indices.map { Self.segmentDistance(point, polygon[$0], polygon[($0 + 1) % polygon.count]) }
        }
        return perPolygon.max { ($0.min() ?? 0) < ($1.min() ?? 0) } ?? []
    }

    /// Audit PLACE-10: the directions of the edges of the deepest polygon that contains the point within `meters` of it.
    func edgeDirections(_ point: SIMD2<Float>, within meters: Float) -> [SIMD2<Float>] {
        let containing = polygons.filter { Self.contains(point, polygon: $0) }
        guard let polygon = containing.max(by: { a, b in
            let da = a.indices.map { Self.segmentDistance(point, a[$0], a[($0 + 1) % a.count]) }.min() ?? 0
            let db = b.indices.map { Self.segmentDistance(point, b[$0], b[($0 + 1) % b.count]) }.min() ?? 0
            return da < db
        }) else { return [] }
        return polygon.indices.compactMap { index in
            let a = polygon[index], b = polygon[(index + 1) % polygon.count]
            return Self.segmentDistance(point, a, b) <= meters ? b - a : nil
        }
    }

    /// Area weighted centroid of all polygons.
    var centroid: SIMD2<Float> {
        var weighted = SIMD2<Float>(0, 0)
        var totalArea: Float = 0
        for polygon in polygons {
            let area = Self.area(of: polygon)
            let mean = polygon.reduce(SIMD2<Float>(0, 0), +) / Float(polygon.count)
            weighted += mean * area
            totalArea += area
        }
        return totalArea > 0 ? weighted / totalArea : weighted
    }

    /// Half the diagonal of the outline's extent: the scale used to judge "near the middle".
    var radius: Float {
        let points = polygons.flatMap { $0 }
        guard let first = points.first else { return 0 }
        let minimum = points.reduce(first) { simd_min($0, $1) }
        let maximum = points.reduce(first) { simd_max($0, $1) }
        return simd_length(maximum - minimum) / 2
    }

    /// Task 143 (store audit pass 12): a saved room or top with a size no room has (a corrupt file) must not hang the
    /// advice or fill the memory. An axis longer than this many steps gets no grid (a kilometre of floor at 0.5 m, 500 m
    /// of top at 0.25 m), and an outline whose grid would hold more points than `maximumGridPoints` gets none (a floor
    /// of 100 by 100 m at 0.5 m). Both are far past any room RoomPlan scans.
    static let maximumStepsPerAxis = 2_000
    static let maximumGridPoints = 40_000

    /// Grid points inside the outline. Each polygon's grid is aligned with its first edge, so a rotated floor
    /// rectangle gets rows parallel to its sides, and centered so the margin is equal on both sides.
    func gridPoints(spacing: Float) -> [SIMD2<Float>] {
        guard spacing > 0 else { return [] }
        var points: [SIMD2<Float>] = []
        for polygon in polygons {
            guard polygon.count >= 3 else { continue }
            let origin = polygon[0]
            let edge = polygon[1] - origin
            guard simd_length(edge) > 0 else { continue }
            let uAxis = simd_normalize(edge)
            let vAxis = SIMD2<Float>(-uAxis.y, uAxis.x)
            let us = polygon.map { simd_dot($0 - origin, uAxis) }
            let vs = polygon.map { simd_dot($0 - origin, vAxis) }
            guard let uMin = us.min(), let uMax = us.max(), let vMin = vs.min(), let vMax = vs.max() else { continue }
            let uSteps = Self.centeredSteps(from: uMin, to: uMax, spacing: spacing)
            let vSteps = Self.centeredSteps(from: vMin, to: vMax, spacing: spacing)
            guard uSteps.count * vSteps.count <= Self.maximumGridPoints else {
                AppLog.app.error("Placement grid skipped: \(uSteps.count * vSteps.count, privacy: .public) points exceeds the limit")
                continue
            }
            for u in uSteps {
                for v in vSteps {
                    let point = origin + u * uAxis + v * vAxis
                    if Self.contains(point, polygon: polygon) { points.append(point) }
                }
            }
        }
        return points
    }

    /// Evenly spaced steps from `lower` to `upper`, centered. Empty when the span is not a finite number of at most
    /// `maximumStepsPerAxis` steps.
    static func centeredSteps(from lower: Float, to upper: Float, spacing: Float) -> [Float] {
        let span = upper - lower
        guard span.isFinite, span >= 0, spacing.isFinite, spacing > 0 else { return [] }
        let steps = (span / spacing).rounded(.down)
        guard steps.isFinite, steps < Float(maximumStepsPerAxis) else { return [] }
        let count = Int(steps) + 1
        let start = lower + (span - Float(count - 1) * spacing) / 2
        return (0..<count).map { start + Float($0) * spacing }
    }

    // MARK: - Planar helpers

    private static func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        a.x * b.y - a.y * b.x
    }

    static func area(of polygon: [SIMD2<Float>]) -> Float {
        guard polygon.count >= 3 else { return 0 }
        var twiceArea: Float = 0
        for index in polygon.indices {
            twiceArea += cross(polygon[index], polygon[(index + 1) % polygon.count])
        }
        return abs(twiceArea) / 2
    }

    /// Either winding. Points on an edge count as inside.
    static func contains(_ point: SIMD2<Float>, polygon: [SIMD2<Float>]) -> Bool {
        guard polygon.count >= 3 else { return false }
        let tolerance: Float = 1e-5
        var hasPositive = false
        var hasNegative = false
        for index in polygon.indices {
            let start = polygon[index]
            let end = polygon[(index + 1) % polygon.count]
            let side = cross(end - start, point - start)
            if side > tolerance { hasPositive = true }
            if side < -tolerance { hasNegative = true }
            if hasPositive && hasNegative { return false }
        }
        return true
    }

    static func segmentDistance(_ point: SIMD2<Float>, _ start: SIMD2<Float>, _ end: SIMD2<Float>) -> Float {
        let edge = end - start
        let lengthSquared = simd_length_squared(edge)
        guard lengthSquared > 0 else { return simd_distance(point, start) }
        let t = min(max(simd_dot(point - start, edge) / lengthSquared, 0), 1)
        return simd_distance(point, start + t * edge)
    }

    /// Andrew's monotone chain. Deterministic for a given input set.
    static func convexHull(_ input: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let points = input.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard points.count >= 3 else { return points }
        func build(_ sequence: [SIMD2<Float>]) -> [SIMD2<Float>] {
            var chain: [SIMD2<Float>] = []
            for point in sequence {
                while chain.count >= 2, cross(chain[chain.count - 1] - chain[chain.count - 2], point - chain[chain.count - 2]) <= 0 {
                    chain.removeLast()
                }
                chain.append(point)
            }
            return chain
        }
        let lower = build(points)
        let upper = build(points.reversed())
        return Array(lower.dropLast()) + Array(upper.dropLast())
    }
}
