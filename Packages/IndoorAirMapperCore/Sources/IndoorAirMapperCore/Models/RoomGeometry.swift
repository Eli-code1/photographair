import Foundation
import simd

public enum SurfaceKind: String, Codable, Sendable, CaseIterable {
    case wall, door, window, opening, floor
}

public enum CaptureConfidence: String, Codable, Sendable {
    case low, medium, high, unknown
}

/// Where a room's geometry came from. `fixture` marks demo or test data so it is never mistaken for a real scan.
public enum GeometrySource: String, Codable, Sendable {
    case roomPlan, fixture
}

/// A rectangle lying in the local XY plane of `transform`, centered on its origin.
/// dimensions.x = width (local X), dimensions.y = height (local Y), dimensions.z = thickness (usually 0).
/// The surface normal is the local Z axis. This matches RoomPlan's CapturedRoom.Surface convention.
public struct RoomSurface: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: SurfaceKind
    public var transform: SpatialTransform
    public var dimensions: CodableVector3
    public var confidence: CaptureConfidence
    /// Only for doors, from RoomPlan when available.
    public var doorIsOpen: Bool?
    public var parentID: UUID?

    public init(
        id: UUID = UUID(),
        kind: SurfaceKind,
        transform: SpatialTransform,
        dimensions: CodableVector3,
        confidence: CaptureConfidence = .unknown,
        doorIsOpen: Bool? = nil,
        parentID: UUID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.transform = transform
        self.dimensions = dimensions
        self.confidence = confidence
        self.doorIsOpen = doorIsOpen
        self.parentID = parentID
    }

    /// The 4 corners in world space, counter-clockwise when seen from local +Z,
    /// starting at the local (-width/2, -height/2) corner.
    public var worldCorners: [SIMD3<Float>] {
        let halfWidth = dimensions.x / 2
        let halfHeight = dimensions.y / 2
        let local: [SIMD3<Float>] = [
            SIMD3(-halfWidth, -halfHeight, 0),
            SIMD3(halfWidth, -halfHeight, 0),
            SIMD3(halfWidth, halfHeight, 0),
            SIMD3(-halfWidth, halfHeight, 0),
        ]
        let matrix = transform.simdMatrix
        return local.map { point in
            let world = matrix * SIMD4<Float>(point, 1)
            return SIMD3<Float>(world.x, world.y, world.z)
        }
    }

    /// The local Z axis in world space, unit length. RoomPlan transforms are rigid, so the axis is
    /// already unit length in practice. A transform whose Z column has collapsed to zero has no
    /// meaningful normal, and the zero vector is returned instead of an invented direction.
    public var worldNormal: SIMD3<Float> {
        let column = transform.simdMatrix.columns.2
        let axis = SIMD3<Float>(column.x, column.y, column.z)
        let length = simd_length(axis)
        guard length > 0 else { return SIMD3<Float>(0, 0, 0) }
        return axis / length
    }
}

/// A box centered on `transform`. dimensions = full extents along local X, Y, Z.
public struct RoomObject: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// RoomPlan category name, for example "table", "storage".
    public var category: String
    public var transform: SpatialTransform
    public var dimensions: CodableVector3
    public var confidence: CaptureConfidence
    /// RoomPlan's object attributes (iOS 17 and later) as "TypeName.caseName", for example
    /// "ChairLegType.star". Nil in files saved before attributes were kept, and when there are none.
    public var attributes: [String]?

    public init(
        id: UUID = UUID(),
        category: String,
        transform: SpatialTransform,
        dimensions: CodableVector3,
        confidence: CaptureConfidence = .unknown,
        attributes: [String]? = nil
    ) {
        self.id = id
        self.category = category
        self.transform = transform
        self.dimensions = dimensions
        self.confidence = confidence
        self.attributes = attributes
    }
}

/// Root of room-geometry.json
public struct RoomGeometry: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var coordinateUnits: String
    public var source: GeometrySource
    public var surfaces: [RoomSurface]
    public var objects: [RoomObject]
    public var capturedAt: Date

    public init(
        schemaVersion: Int = SchemaVersion.current,
        coordinateUnits: String = CoordinateUnits.meters,
        source: GeometrySource,
        surfaces: [RoomSurface] = [],
        objects: [RoomObject] = [],
        capturedAt: Date
    ) {
        self.schemaVersion = schemaVersion
        self.coordinateUnits = coordinateUnits
        self.source = source
        self.surfaces = surfaces
        self.objects = objects
        self.capturedAt = capturedAt
    }
}
