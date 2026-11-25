import Foundation
import simd

/// Numbers a reviewer can read directly: room size and volume, derived from stored geometry (spec §56).
/// Every field is `nil`, never zero, when the geometry cannot support it (empty room, spec §148 review focus 4).
public struct RoomDimensions: Equatable, Sendable {
    /// The room's size along its own walls, seen from above (`RoomFootprint`): the side of the
    /// smallest rectangle around the floor that runs closer to the world X axis.
    public var widthMeters: Double
    /// The other side of that rectangle, closer to the world Z axis.
    public var lengthMeters: Double
    public var heightMeters: Double?
    public var floorAreaSquareMeters: Double?
    public var volumeCubicMeters: Double?
    /// True when the size is rough: no floor was scanned (the area is the box around the walls), the walls
    /// don't close into one loop (the area is the floor's rectangle, which may hold floor outside the walls),
    /// or the walls differ in height (the height is their mean). Audit H6.
    public var volumeIsApproximate: Bool

    public init(
        widthMeters: Double,
        lengthMeters: Double,
        heightMeters: Double?,
        floorAreaSquareMeters: Double?,
        volumeCubicMeters: Double?,
        volumeIsApproximate: Bool
    ) {
        self.widthMeters = widthMeters
        self.lengthMeters = lengthMeters
        self.heightMeters = heightMeters
        self.floorAreaSquareMeters = floorAreaSquareMeters
        self.volumeCubicMeters = volumeCubicMeters
        self.volumeIsApproximate = volumeIsApproximate
    }
}

public extension RoomGeometry {
    /// The lowest corner of any surface, or nil when there are no surfaces at all.
    var boundsMin: SIMD3<Float>? {
        let corners = surfaces.flatMap { $0.worldCorners }
        guard let x = corners.map(\.x).min(), let y = corners.map(\.y).min(), let z = corners.map(\.z).min() else {
            return nil
        }
        return SIMD3<Float>(x, y, z)
    }

    /// The highest corner of any surface, or nil when there are no surfaces at all.
    var boundsMax: SIMD3<Float>? {
        let corners = surfaces.flatMap { $0.worldCorners }
        guard let x = corners.map(\.x).max(), let y = corners.map(\.y).max(), let z = corners.map(\.z).max() else {
            return nil
        }
        return SIMD3<Float>(x, y, z)
    }

    /// RoomPlan always reports a floor surface when it sees one, so that is the authoritative source.
    /// A capture that stopped short of the floor still has walls, so the lowest wall corner is the
    /// fallback. Nil only when there is no floor and no wall to infer it from.
    var floorY: Float? {
        let floorCorners = surfaces.filter { $0.kind == .floor }.flatMap { $0.worldCorners }
        if let lowestFloorPoint = floorCorners.map(\.y).min() {
            return lowestFloorPoint
        }
        let wallCorners = surfaces.filter { $0.kind == .wall }.flatMap { $0.worldCorners }
        return wallCorners.map(\.y).min()
    }

    /// RoomPlan never emits a ceiling surface, so the ceiling height is always inferred from the top
    /// edge of the walls (spec: a captured room has no ceiling surface).
    var ceilingY: Float? {
        surfaces.filter { $0.kind == .wall }.flatMap { $0.worldCorners }.map(\.y).max()
    }

    /// Nil only when there are no surfaces to measure at all; individual fields inside are nil when
    /// only part of the room is known, so a partial scan never gets reported as a zero-size room.
    var dimensions: RoomDimensions? {
        guard let minBound = boundsMin, let maxBound = boundsMax else { return nil }

        // A scan is rarely along the world axes, and the box around a turned room is larger than
        // the room, so the sizes are taken along the room's own walls when the outline allows it.
        let outline = surfaces.contains { $0.kind == .floor }
            ? surfaces.filter { $0.kind == .floor }.flatMap(\.worldCorners)
            : surfaces.filter { $0.kind == .wall }.flatMap(\.worldCorners)
        let footprint = RoomFootprint.rectangle(around: outline)
        let width = footprint?.width ?? Double(maxBound.x - minBound.x)
        let length = footprint?.length ?? Double(maxBound.z - minBound.z)
        // Audit H6: the volume feeds the fresh air math, so the floor inside the walls when they close (an L
        // shaped room's rectangle holds a third more), and the walls' own height, not the tallest wall's.
        let walls = surfaces.filter { $0.kind == .wall }
        let wallHeight = floorY.flatMap { RoomWallLoop.height(walls: walls, floorY: $0) }
        let height: Double? = wallHeight?.meters
        let floorSurfaces = surfaces.filter { $0.kind == .floor }
        let rectangles = floorSurfaces.reduce(0) { $0 + Double($1.dimensions.x) * Double($1.dimensions.y) }
        // Review of task 92, L1: a loop far smaller than the floor (or the box around the walls) isn't the room's.
        let loop = RoomWallLoop(walls: walls).flatMap { found -> RoomWallLoop? in
            let around = floorSurfaces.isEmpty ? width * length : rectangles
            return found.areaSquareMeters >= max(RoomWallLoop.smallestAreaSquareMeters, RoomWallLoop.smallestShareOfTheFloor * around) ? found : nil
        }

        let floorArea: Double
        var isApproximate = wallHeight?.isRough ?? false
        if floorSurfaces.isEmpty {
            // No captured floor: the floor inside the walls, else the box around them.
            floorArea = loop?.areaSquareMeters ?? width * length
            isApproximate = true
        } else {
            // The floor can't be larger than its walls, nor the walls than the floor RoomPlan saw.
            floorArea = loop.map { min($0.areaSquareMeters, rectangles) } ?? rectangles
            if loop == nil { isApproximate = true }
        }

        let volume: Double? = height.map { floorArea * $0 }

        return RoomDimensions(
            widthMeters: width,
            lengthMeters: length,
            heightMeters: height,
            floorAreaSquareMeters: floorArea,
            volumeCubicMeters: volume,
            volumeIsApproximate: isApproximate
        )
    }

    var spatialContext: RoomSpatialContext {
        RoomSpatialContext(floorY: floorY, ceilingY: ceilingY)
    }
}
