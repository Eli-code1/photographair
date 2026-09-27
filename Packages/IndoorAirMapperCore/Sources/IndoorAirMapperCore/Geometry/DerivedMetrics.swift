import Foundation
import simd

/// Distances and heights for a single sampler, derived from stored geometry and annotations (spec §56).
/// Every field is nil, never zero, when the input it depends on is missing (spec §148 review focus 4):
/// no geometry means no floor to measure from, no HVAC means no vent to measure to.
public struct SamplerMetrics: Equatable, Sendable {
    public var heightAboveFloorMeters: Double?
    public var nearestVentMeters: Double?
    public var nearestSupplyMeters: Double?
    public var nearestReturnMeters: Double?
    public var nearestWallMeters: Double?
    public var nearestDoorMeters: Double?

    public init(
        heightAboveFloorMeters: Double?,
        nearestVentMeters: Double?,
        nearestSupplyMeters: Double?,
        nearestReturnMeters: Double?,
        nearestWallMeters: Double?,
        nearestDoorMeters: Double?
    ) {
        self.heightAboveFloorMeters = heightAboveFloorMeters
        self.nearestVentMeters = nearestVentMeters
        self.nearestSupplyMeters = nearestSupplyMeters
        self.nearestReturnMeters = nearestReturnMeters
        self.nearestWallMeters = nearestWallMeters
        self.nearestDoorMeters = nearestDoorMeters
    }
}

public enum DerivedMetrics {
    public static func samplerMetrics(for sampler: SamplerAnnotation, annotations: RoomAnnotations, geometry: RoomGeometry?) -> SamplerMetrics {
        let position = sampler.transform.position

        let heightAboveFloor = heightAboveFloor(of: position, geometry: geometry)

        let supplies = annotations.hvac.filter { $0.type == .supply }
        let returns = annotations.hvac.filter { $0.type == .returnAir }

        let wallSurfaces = geometry?.surfaces.filter { $0.kind == .wall } ?? []
        let doorSurfaces = geometry?.surfaces.filter { $0.kind == .door } ?? []

        return SamplerMetrics(
            heightAboveFloorMeters: heightAboveFloor,
            nearestVentMeters: nearestDistance(from: position, to: annotations.hvac),
            nearestSupplyMeters: nearestDistance(from: position, to: supplies),
            nearestReturnMeters: nearestDistance(from: position, to: returns),
            nearestWallMeters: nearestRectangleDistance(from: position, surfaces: wallSurfaces),
            nearestDoorMeters: nearestRectangleDistance(from: position, surfaces: doorSurfaces)
        )
    }

    /// Height of a point above the room's floor, nil without geometry to measure from. The one
    /// definition of "height above the floor", for stored samplers and for a position still being
    /// placed, so the two never disagree.
    public static func heightAboveFloor(of position: SIMD3<Float>, geometry: RoomGeometry?) -> Double? {
        geometry?.floorY.map { Double(position.y - $0) }
    }

    /// All (supply, return) pairs in the room, for a "supply X is N m from return Y" style readout.
    /// Empty when either list is empty, never a fabricated pairing (spec §148 review focus 4).
    public static func supplyToReturnDistances(annotations: RoomAnnotations) -> [(supplyID: UUID, returnID: UUID, meters: Double)] {
        let supplies = annotations.hvac.filter { $0.type == .supply }
        let returns = annotations.hvac.filter { $0.type == .returnAir }
        var results: [(supplyID: UUID, returnID: UUID, meters: Double)] = []
        for supply in supplies {
            for returnVent in returns {
                let meters = Double(SpatialMath.distance(supply.transform.position, returnVent.transform.position))
                results.append((supplyID: supply.id, returnID: returnVent.id, meters: meters))
            }
        }
        return results
    }

    private static func nearestDistance(from point: SIMD3<Float>, to hvac: [HVACAnnotation]) -> Double? {
        hvac.map { Double(SpatialMath.distance(point, $0.transform.position)) }.min()
    }

    private static func nearestRectangleDistance(from point: SIMD3<Float>, surfaces: [RoomSurface]) -> Double? {
        surfaces.compactMap { distanceToRectangle(point: point, corners: $0.worldCorners) }.min()
    }

    /// The distance from `point` to the closest point ON the rectangle (never the infinite plane it
    /// lies in). `corners` are 4 coplanar points in perimeter order, as `RoomSurface.worldCorners`
    /// returns them: corner 0 to 1 is one edge, corner 0 to 3 is the adjacent edge, and the two are
    /// perpendicular. Projecting onto each edge independently and clamping to 0...1 finds the nearest
    /// point on the rectangle because those two edge directions are orthogonal.
    /// Shared inside the package with `ScanAlignmentCheck`.
    static func distanceToRectangle(point: SIMD3<Float>, corners: [SIMD3<Float>]) -> Double? {
        guard corners.count == 4 else { return nil }
        let origin = corners[0]
        let uAxis = corners[1] - origin
        let vAxis = corners[3] - origin
        let uLengthSquared = simd_length_squared(uAxis)
        let vLengthSquared = simd_length_squared(vAxis)
        // A degenerate (zero-size) rectangle has no meaningful nearest point.
        guard uLengthSquared > 1e-12, vLengthSquared > 1e-12 else { return nil }

        let toPoint = point - origin
        let u = min(max(simd_dot(toPoint, uAxis) / uLengthSquared, 0), 1)
        let v = min(max(simd_dot(toPoint, vAxis) / vLengthSquared, 0), 1)
        let nearestPoint = origin + u * uAxis + v * vAxis
        return Double(simd_distance(point, nearestPoint))
    }
}
