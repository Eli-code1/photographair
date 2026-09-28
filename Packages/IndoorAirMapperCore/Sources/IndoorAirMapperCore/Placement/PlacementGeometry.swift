import Foundation
import simd

/// A room object with the short label the facts use for it ("F1"), numbered in scan order.
struct PlacementLabeledObject: Sendable {
    let label: String
    let object: RoomObject
}

/// A door, window, or opening with its label ("D1", "W1", "O1").
struct PlacementLabeledOpening: Sendable {
    let label: String
    let kind: SurfaceKind
    let corners: [SIMD3<Float>]
}

/// A confirmed HVAC feature with its label ("V1"). Only user-confirmed features are facts; an unconfirmed
/// automatic candidate is a guess and is left out.
struct PlacementLabeledVent: Sendable {
    let label: String
    let type: HVACType
    let position: SIMD3<Float>
    /// Only the direction the user chose. A direction inferred from the discharge pattern is not a measurement.
    let measuredDirection: SIMD3<Float>?
}

/// The scanned room reduced to what the placement facts measure. Built once per request.
struct PlacementGeometry: Sendable {
    let floorY: Float
    let ceilingY: Float?
    let footprint: PlacementFootprint?
    let floorAreaSquareMeters: Double?
    let wallCorners: [[SIMD3<Float>]]
    let openings: [PlacementLabeledOpening]
    let objects: [PlacementLabeledObject]
    let vents: [PlacementLabeledVent]
    let samplers: [SIMD3<Float>]

    /// RoomPlan categories that are places people sit or lie. Reported as seats, a plain fact about the object.
    static let seatCategories: Set<String> = ["sofa", "chair", "bed"]

    /// Nil when there is no geometry or no floor height can be inferred from it.
    init?(geometry: RoomGeometry?, annotations: RoomAnnotations) {
        guard let geometry, let floorY = geometry.floorY, floorY.isFinite else { return nil }
        self.floorY = floorY
        ceilingY = geometry.ceilingY
        footprint = PlacementFootprint(geometry: geometry)
        // Not `geometry.dimensions?.floorAreaSquareMeters`: that falls back to the bounding box when no floor was
        // scanned, and the facts must say "not measured" then instead of an approximation.
        let floors = geometry.surfaces.filter { $0.kind == .floor }
        floorAreaSquareMeters = floors.isEmpty ? nil : floors.reduce(0) { $0 + Double(abs($1.dimensions.x * $1.dimensions.y)) }
        wallCorners = geometry.surfaces.filter { $0.kind == .wall }.map(\.worldCorners)

        var openings: [PlacementLabeledOpening] = []
        for (kind, prefix) in [(SurfaceKind.door, "D"), (.window, "W"), (.opening, "O")] {
            for (index, surface) in geometry.surfaces.filter({ $0.kind == kind }).enumerated() {
                openings.append(PlacementLabeledOpening(label: "\(prefix)\(index + 1)", kind: kind, corners: surface.worldCorners))
            }
        }
        self.openings = openings
        objects = geometry.objects.enumerated().map { PlacementLabeledObject(label: "F\($0.offset + 1)", object: $0.element) }
        vents = annotations.hvac
            .filter { $0.userConfirmed && SpatialMath.isFinite($0.transform.position) }
            .enumerated()
            .map { index, vent in
                PlacementLabeledVent(label: "V\(index + 1)", type: vent.type, position: vent.transform.position, measuredDirection: AirflowVents.unit(vent.direction?.simd))
            }
        samplers = annotations.samplers.map { $0.transform.position }.filter(SpatialMath.isFinite)
    }

    var seats: [PlacementLabeledObject] {
        objects.filter { Self.seatCategories.contains($0.object.category.lowercased()) }
    }

    // MARK: - Distances in meters

    func nearestWallDistance(_ point: SIMD3<Float>) -> Float? {
        wallCorners.compactMap { DerivedMetrics.distanceToRectangle(point: point, corners: $0) }.min().map(Float.init)
    }

    func openingDistance(_ point: SIMD3<Float>, _ opening: PlacementLabeledOpening) -> Float? {
        DerivedMetrics.distanceToRectangle(point: point, corners: opening.corners).map(Float.init)
    }

    /// Distance to the closest point of the object's box (0 inside it).
    func distance(_ point: SIMD3<Float>, to object: RoomObject) -> Float? {
        guard let local = PlacementObjectGeometry.localPoint(point, in: object) else { return nil }
        let half = simd_abs(object.dimensions.simd) / 2
        return simd_length(simd_max(simd_abs(local) - half, SIMD3<Float>(repeating: 0)))
    }

    /// True when the point lies inside any object's box other than `excluded`.
    func isInsideObject(_ point: SIMD3<Float>, excluding excluded: UUID?) -> Bool {
        objects.contains { labeled in
            labeled.object.id != excluded && PlacementObjectGeometry.localPoint(point, in: labeled.object).map { local in
                all(simd_abs(local) .<= simd_abs(labeled.object.dimensions.simd) / 2)
            } ?? false
        }
    }

    /// True when the point is within `margin` (horizontally) of any object's footprint.
    func isOverObjectFootprint(_ point: SIMD3<Float>, margin: Float) -> Bool {
        objects.contains { labeled in
            guard let local = PlacementObjectGeometry.localPoint(point, in: labeled.object) else { return false }
            let half = simd_abs(labeled.object.dimensions.simd) / 2
            return abs(local.x) <= half.x + margin && abs(local.z) <= half.z + margin
        }
    }

    /// Whether the straight segment from a supply to a spot passes through a wall, door, window, or piece of
    /// furniture. Crossings within a few centimeters of either end are the vent's own mounting surface or the
    /// surface the spot sits on, not an obstruction.
    func lineFromSupply(_ supply: SIMD3<Float>, to point: SIMD3<Float>, supportingObjectID: UUID?) -> PlacementLineOfSight {
        let length = simd_distance(supply, point)
        guard length > 2 * Self.endTolerance else { return .clear }
        let direction = (point - supply) / length
        let start = supply + direction * Self.endTolerance
        let end = point - direction * Self.endTolerance
        for corners in wallCorners where SpatialMath.segmentIntersection(from: start, to: end, rectangleCorners: corners) != nil {
            return .blocked(by: "a wall")
        }
        for opening in openings where SpatialMath.segmentIntersection(from: start, to: end, rectangleCorners: opening.corners) != nil {
            return .blocked(by: opening.label)
        }
        for labeled in objects where labeled.object.id != supportingObjectID {
            if PlacementObjectGeometry.segmentEntersBox(from: start, to: end, object: labeled.object) {
                return .blocked(by: labeled.label)
            }
        }
        return .clear
    }

    private static let endTolerance: Float = 0.03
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

    /// The object's local Y axis must point within 8 degrees of world up, or its top is not level.
    static func isUpright(_ object: RoomObject) -> Bool {
        let column = object.transform.simdMatrix.columns.1
        let axis = SIMD3<Float>(column.x, column.y, column.z)
        let length = simd_length(axis)
        guard length > 0 else { return false }
        return axis.y / length > uprightMinimumCosine
    }

    /// cos(8 degrees).
    private static let uprightMinimumCosine: Float = 0.99

    /// Slab test in the object's local frame.
    static func segmentEntersBox(from a: SIMD3<Float>, to b: SIMD3<Float>, object: RoomObject) -> Bool {
        guard let localA = localPoint(a, in: object), let localB = localPoint(b, in: object) else { return false }
        let half = simd_abs(object.dimensions.simd) / 2
        let direction = localB - localA
        var near: Float = 0
        var far: Float = 1
        for axis in 0..<3 {
            if abs(direction[axis]) < 1e-6 {
                if abs(localA[axis]) > half[axis] { return false }
                continue
            }
            let first = (-half[axis] - localA[axis]) / direction[axis]
            let second = (half[axis] - localA[axis]) / direction[axis]
            near = max(near, min(first, second))
            far = min(far, max(first, second))
            if near > far { return false }
        }
        return true
    }
}
