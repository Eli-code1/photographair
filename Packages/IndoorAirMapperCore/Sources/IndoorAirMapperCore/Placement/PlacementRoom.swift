import Foundation
import simd

/// A spot the advisor considers: where the sampler's air intake would be.
struct PlacementCandidate: Sendable {
    let position: SIMD3<Float>
    let heightAboveFloorMeters: Double
    /// Nil for a sampler on a stand.
    let supportingObject: RoomObject?

    var requiresStand: Bool { supportingObject == nil }
}

/// A supply vent reduced to what placement needs: where it is and where it throws air.
struct PlacementSupply: Sendable {
    let position: SIMD3<Float>
    let dischargeDirections: [SIMD3<Float>]
}

/// Everything about the room the rules and the scoring read, computed once per advice.
struct PlacementRoom: Sendable {
    let floorY: Float
    let footprint: PlacementFootprint?
    let wallCorners: [[SIMD3<Float>]]
    /// Doors, windows, and open passages: all draft sources.
    let openingCorners: [[SIMD3<Float>]]
    let objects: [RoomObject]
    let supplies: [PlacementSupply]
    /// Returns and exhausts. Both draw room air out, so both are treated alike here.
    let sinks: [SIMD3<Float>]
    let samplers: [SIMD3<Float>]
    /// Estimated streamlines that end at a return or exhaust. Empty without an airflow estimate.
    let sinkStreamlines: [[SIMD3<Float>]]
    let hasAirflowEstimate: Bool
    let hasAnyVent: Bool

    /// Nil when there is no geometry or no floor height can be inferred from it.
    init?(geometry: RoomGeometry?, annotations: RoomAnnotations, airflow: AirflowEstimate?) {
        guard let geometry, let floorY = geometry.floorY, floorY.isFinite else { return nil }
        self.floorY = floorY
        footprint = PlacementFootprint(geometry: geometry)
        wallCorners = geometry.surfaces.filter { $0.kind == .wall }.map(\.worldCorners)
        openingCorners = geometry.surfaces
            .filter { $0.kind == .door || $0.kind == .window || $0.kind == .opening }
            .map(\.worldCorners)
        objects = geometry.objects
        let finiteHVAC = annotations.hvac.filter { SpatialMath.isFinite($0.transform.position) }
        supplies = finiteHVAC.filter { $0.type == .supply }.map {
            PlacementSupply(position: $0.transform.position, dischargeDirections: AirflowVents.dischargeDirections(for: $0))
        }
        sinks = finiteHVAC.filter(AirflowVents.isSink).map { $0.transform.position }
        hasAnyVent = !finiteHVAC.isEmpty
        samplers = annotations.samplers.map { $0.transform.position }.filter(SpatialMath.isFinite)
        hasAirflowEstimate = airflow != nil
        sinkStreamlines = (airflow?.streamlines ?? [])
            .filter { $0.termination == .reachedSink }
            .map { $0.points.map(\.simd).filter(SpatialMath.isFinite) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Distances, all in meters, nil when there is nothing to measure to

    func nearestSupplyDistance(_ point: SIMD3<Float>) -> Float? {
        supplies.map { simd_distance(point, $0.position) }.min()
    }

    func nearestSinkDistance(_ point: SIMD3<Float>) -> Float? {
        sinks.map { simd_distance(point, $0) }.min()
    }

    func nearestSamplerDistance(_ point: SIMD3<Float>) -> Float? {
        samplers.map { simd_distance(point, $0) }.min()
    }

    func nearestOpeningDistance(_ point: SIMD3<Float>) -> Float? {
        Self.nearestRectangleDistance(point, openingCorners)
    }

    /// The nearer of a scanned wall and the edge of the floor outline. On a partial scan the floor edge usually
    /// is a wall RoomPlan did not capture, and near-wall air is just as still there.
    func nearestWallDistance(_ point: SIMD3<Float>) -> Float? {
        let wall = Self.nearestRectangleDistance(point, wallCorners)
        let edge = footprint?.edgeDistance(PlacementFootprint.flatten(point))
        switch (wall, edge) {
        case let (wall?, edge?): return min(wall, edge)
        case let (wall?, nil): return wall
        case let (nil, edge?): return edge
        case (nil, nil): return nil
        }
    }

    /// Horizontal distance from the middle of the floor outline, relative to the outline's size (0 at the middle).
    func relativeDistanceFromCenter(_ point: SIMD3<Float>) -> (meters: Float, relative: Float)? {
        guard let footprint, footprint.radius > 0 else { return nil }
        let meters = simd_distance(PlacementFootprint.flatten(point), footprint.centroid)
        return (meters, meters / footprint.radius)
    }

    /// How far the point is from where air is estimated to travel toward a return. With an airflow estimate this is
    /// the nearest streamline that reached a sink. Without one, it is the straight path from the supplies' centroid
    /// to the nearest return, seen from above. Nil when neither exists.
    func returnPathDistance(_ point: SIMD3<Float>) -> Float? {
        if !sinkStreamlines.isEmpty {
            return sinkStreamlines.compactMap { Self.polylineDistance(point, $0) }.min()
        }
        guard !supplies.isEmpty, let nearestSink = sinks.min(by: { simd_distance(point, $0) < simd_distance(point, $1) }) else {
            return nil
        }
        let centroid = supplies.map(\.position).reduce(SIMD3<Float>(0, 0, 0), +) / Float(supplies.count)
        return PlacementFootprint.segmentDistance(
            PlacementFootprint.flatten(point), PlacementFootprint.flatten(centroid), PlacementFootprint.flatten(nearestSink)
        )
    }

    /// True when the point lies inside any object's box other than `excluded`.
    func isInsideObject(_ point: SIMD3<Float>, excluding excluded: UUID?) -> Bool {
        objects.contains { object in
            object.id != excluded && PlacementObjectGeometry.localPoint(point, in: object).map { local in
                all(simd_abs(local) .<= simd_abs(object.dimensions.simd) / 2)
            } ?? false
        }
    }

    /// True when the point is over an object's footprint grown by `margin` on every side.
    func isOverObjectFootprint(_ point: SIMD3<Float>, margin: Float) -> Bool {
        objects.contains { object in
            guard let local = PlacementObjectGeometry.localPoint(point, in: object) else { return false }
            let half = simd_abs(object.dimensions.simd) / 2
            return abs(local.x) <= half.x + margin && abs(local.z) <= half.z + margin
        }
    }

    private static func nearestRectangleDistance(_ point: SIMD3<Float>, _ rectangles: [[SIMD3<Float>]]) -> Float? {
        rectangles.compactMap { DerivedMetrics.distanceToRectangle(point: point, corners: $0) }.min().map(Float.init)
    }

    private static func polylineDistance(_ point: SIMD3<Float>, _ polyline: [SIMD3<Float>]) -> Float? {
        guard let first = polyline.first else { return nil }
        guard polyline.count > 1 else { return simd_distance(point, first) }
        var best = Float.greatestFiniteMagnitude
        for index in 1..<polyline.count {
            let start = polyline[index - 1]
            let edge = polyline[index] - start
            let lengthSquared = simd_length_squared(edge)
            let t = lengthSquared > 0 ? min(max(simd_dot(point - start, edge) / lengthSquared, 0), 1) : 0
            best = min(best, simd_distance(point, start + t * edge))
        }
        return best
    }
}

/// Object boxes in their own frame. RoomPlan objects stand upright (rotated about world Y only), so their top face
/// is the local +Y face.
enum PlacementObjectGeometry {
    /// A point in the object's local frame, or nil for a singular (corrupt) transform.
    static func localPoint(_ point: SIMD3<Float>, in object: RoomObject) -> SIMD3<Float>? {
        let matrix = object.transform.simdMatrix
        guard abs(matrix.determinant) > 1e-6 else { return nil }
        let local = matrix.inverse * SIMD4<Float>(point, 1)
        return SIMD3<Float>(local.x, local.y, local.z)
    }

    /// The object's local Y axis must point within a few degrees of world up, or its "top" is not a flat surface.
    static func isUpright(_ object: RoomObject) -> Bool {
        let column = object.transform.simdMatrix.columns.1
        let axis = SIMD3<Float>(column.x, column.y, column.z)
        let length = simd_length(axis)
        guard length > 0 else { return false }
        return axis.y / length > uprightMinimumCosine
    }

    /// cos(8 degrees). RoomPlan reports furniture upright, so anything tilted more is corrupt or not a surface.
    private static let uprightMinimumCosine: Float = 0.99
}
