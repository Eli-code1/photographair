import Foundation
import simd

/// A room object with the short label the facts use for it ("F1"), numbered in scan order.
struct PlacementLabeledObject: Sendable {
    let label: String
    let object: RoomObject
    /// Computed once: the placement code asks about thousands of points per room.
    let worldToLocal: simd_float4x4?
    let halfSize: SIMD3<Float>
    let center: SIMD3<Float>
    /// Half diagonal of the box, and of its footprint seen from above: quick "cannot be within" tests.
    let boundingRadius: Float
    let footprintRadius: Float

    init(label: String, object: RoomObject) {
        self.label = label
        self.object = object
        let matrix = object.transform.simdMatrix
        // A singular (corrupt) transform has no inside to test.
        worldToLocal = abs(matrix.determinant) > 1e-6 ? matrix.inverse : nil
        halfSize = simd_abs(object.dimensions.simd) / 2
        center = SIMD3(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        boundingRadius = simd_length(halfSize)
        footprintRadius = simd_length(SIMD2(halfSize.x, halfSize.z))
    }

    func local(_ point: SIMD3<Float>) -> SIMD3<Float>? {
        guard let worldToLocal else { return nil }
        let result = worldToLocal * SIMD4<Float>(point, 1)
        return SIMD3<Float>(result.x, result.y, result.z)
    }
}

/// A door, window, or opening with its label ("D1", "W1", "O1").
struct PlacementLabeledOpening: Sendable {
    let label: String
    let kind: SurfaceKind
    let corners: [SIMD3<Float>]
    /// The room's name for a door or window ("Window 2"), nil for a plain opening.
    var name: String?
    /// Whether it lets air through now: the geometry's `doorIsOpen`, which `RoomOpenings.currentGeometry` sets
    /// to the current state. Nil when not known.
    var isOpen: Bool?
}

/// A confirmed HVAC feature with its label ("V1"). Only user-confirmed features are facts; an unconfirmed
/// automatic candidate is a guess and is left out.
struct PlacementLabeledVent: Sendable {
    /// "V1", for the facts given to the on-device model.
    let label: String
    /// "Supply 1", the name the rest of the app uses, for every text the person reads.
    let name: String
    let type: HVACType
    let position: SIMD3<Float>
    /// Only the direction the user chose. A direction inferred from the discharge pattern is not a measurement.
    let measuredDirection: SIMD3<Float>?
    /// Task 143 (store audit pass 12): every throw the user chose: `measuredDirection`, and its opposite too for a vent
    /// set to blow to two sides. Empty when no direction was chosen.
    var measuredDirections: [SIMD3<Float>] = []
    /// Directions the user gave, either as a direction or as a downward or four-way discharge pattern. Empty when
    /// neither was given, so the air stream is not known.
    let knownDischargeDirections: [SIMD3<Float>]
    /// Audit H14: no direction or pattern was given, so the throw is the airflow picture's (straight out of its face).
    var directionIsAssumed = false
    /// Review 2, L4: with no surface facing, the assumed throw is straight down (as the airflow picture draws it).
    var assumedThrowIsDown = false
}

/// The scanned room reduced to what the placement facts measure. Built once per request.
struct PlacementGeometry: Sendable {
    let floorY: Float
    let ceilingY: Float?
    let footprint: PlacementFootprint?
    /// The walls seen from above. The floor of a scan is one rectangle, and in a room that is no rectangle it
    /// reaches behind the walls, so the floor alone does not say what is inside the room.
    let wallOutline: AirflowWallOutline
    let floorAreaSquareMeters: Double?
    let wallCorners: [[SIMD3<Float>]]
    /// The walls' feet seen from above, cut at doors, openings and open windows, without low walls: what the way air
    /// goes must go round (`PlacementAirWay`).
    let wallFeet: [PlacementWallFoot]
    let openings: [PlacementLabeledOpening]
    let objects: [PlacementLabeledObject]
    let vents: [PlacementLabeledVent]
    let samplers: [SIMD3<Float>]
    /// The user's IDs of the placed samplers, in the same order as `samplers`. Used only to say which sampler blocks
    /// a spot; never sent to the language model.
    let samplerIDs: [String]

    /// RoomPlan categories that are places people sit or lie. Reported as seats, a plain fact about the object.
    static let seatCategories: Set<String> = ["sofa", "chair", "bed"]

    /// Nil when there is no geometry or no floor height can be inferred from it.
    init?(geometry: RoomGeometry?, annotations: RoomAnnotations) {
        guard let geometry, let floorY = geometry.floorY, floorY.isFinite else { return nil }
        self.floorY = floorY
        ceilingY = geometry.ceilingY
        footprint = PlacementFootprint(geometry: geometry)
        wallOutline = AirflowWallOutline(walls: geometry.surfaces.filter { $0.kind == .wall })
        // Not `geometry.dimensions?.floorAreaSquareMeters`: that falls back to the bounding box when no floor was
        // scanned, and the facts must say "not measured" then instead of an approximation.
        let floors = geometry.surfaces.filter { $0.kind == .floor }
        floorAreaSquareMeters = floors.isEmpty ? nil : floors.reduce(0) { $0 + Double(abs($1.dimensions.x * $1.dimensions.y)) }
        wallCorners = geometry.surfaces.filter { $0.kind == .wall }.map(\.worldCorners)

        var openings: [PlacementLabeledOpening] = []
        let names = OpeningNumbering.names(in: geometry, annotations: annotations)
        for (kind, prefix) in [(SurfaceKind.door, "D"), (.window, "W"), (.opening, "O")] {
            for (index, surface) in geometry.surfaces.filter({ $0.kind == kind }).enumerated() {
                openings.append(PlacementLabeledOpening(
                    label: "\(prefix)\(index + 1)", kind: kind, corners: surface.worldCorners,
                    name: names[surface.id], isOpen: kind == .opening ? true : surface.doorIsOpen
                ))
            }
        }
        self.openings = openings
        let outline = wallOutline
        wallFeet = PlacementWallFoot.airWalls(wallCorners: wallCorners, openings: openings, floorY: floorY, isInside: { outline.isWalledIn($0) })
        objects = geometry.objects.enumerated().map { PlacementLabeledObject(label: "F\($0.offset + 1)", object: $0.element) }
        vents = annotations.hvac
            .filter { $0.userConfirmed && SpatialMath.isFinite($0.transform.position) }
            .enumerated()
            .map { index, vent in
                let chosen = AirflowVents.unit(vent.direction?.simd)
                // Audit H14: a supply, and a vent of unknown type (it may be one), throws as the airflow picture draws
                // it: the chosen direction (both ways when it blows both ways), the pattern, else straight out of its face.
                var asSupply = vent
                asSupply.type = .supply
                let mayBeSupply = vent.type == .supply || vent.type == .unknown
                let fromPattern = vent.dischargePattern == .downward || vent.dischargePattern == .fourWay || vent.dischargePattern == .linear
                var labeled = PlacementLabeledVent(
                    label: "V\(index + 1)", name: ReviewInspectorFormatter.ventName(vent.id, in: annotations.hvac), type: vent.type, position: vent.transform.position,
                    measuredDirection: chosen, knownDischargeDirections: mayBeSupply ? AirflowVents.dischargeDirections(for: asSupply) : []
                )
                labeled.directionIsAssumed = mayBeSupply && VentDischargeDirections.directions(for: asSupply).isEmpty && !fromPattern
                labeled.assumedThrowIsDown = AirflowVents.unit(vent.surfaceNormal?.simd) == nil
                labeled.measuredDirections = chosen.map { vent.blowsBothWays == true ? [$0, -$0] : [$0] } ?? []
                return labeled
            }
        let placed = annotations.samplers.filter { SpatialMath.isFinite($0.transform.position) }
        samplers = placed.map { $0.transform.position }
        samplerIDs = placed.map(\.samplerID)
        seats = objects.filter { Self.seatCategories.contains($0.object.category.lowercased()) }
        outlineCenter = footprint?.centroid
        outlineRadius = footprint?.radius
    }

    let seats: [PlacementLabeledObject]
    /// The middle of the floor outline and its half diagonal, computed once.
    let outlineCenter: SIMD2<Float>?
    let outlineRadius: Float?

    // MARK: - Distances in meters

    func nearestWallDistance(_ point: SIMD3<Float>) -> Float? {
        wallCorners.compactMap { DerivedMetrics.distanceToRectangle(point: point, corners: $0) }.min().map(Float.init)
    }

    func openingDistance(_ point: SIMD3<Float>, _ opening: PlacementLabeledOpening) -> Float? {
        DerivedMetrics.distanceToRectangle(point: point, corners: opening.corners).map(Float.init)
    }

    /// Distance to the closest point of the object's box (0 inside it).
    func distance(_ point: SIMD3<Float>, to labeled: PlacementLabeledObject) -> Float? {
        guard let local = labeled.local(point) else { return nil }
        return simd_length(simd_max(simd_abs(local) - labeled.halfSize, SIMD3<Float>(repeating: 0)))
    }

    /// True when the point lies inside any object's box other than `excluded`.
    func isInsideObject(_ point: SIMD3<Float>, excluding excluded: UUID?) -> Bool {
        objects.contains { labeled in
            labeled.object.id != excluded
                && simd_distance(point, labeled.center) <= labeled.boundingRadius
                && (labeled.local(point).map { all(simd_abs($0) .<= labeled.halfSize) } ?? false)
        }
    }

    /// True when the point lies inside the walls of the room, seen from above. A room with fewer than three
    /// walls has no outline, and every point counts as inside.
    func isInsideWalls(_ point: SIMD3<Float>) -> Bool {
        wallOutline.contains(point)
    }

    /// True when the point is within `margin` (horizontally) of any object's footprint.
    func isOverObjectFootprint(_ point: SIMD3<Float>, margin: Float) -> Bool {
        objects.contains { labeled in
            let horizontal = simd_length(SIMD2(point.x - labeled.center.x, point.z - labeled.center.z))
            // The footprint grown by `margin` lies within its half diagonal plus margin times the square root of two.
            guard horizontal <= labeled.footprintRadius + margin * 1.5, let local = labeled.local(point) else { return false }
            return abs(local.x) <= labeled.halfSize.x + margin && abs(local.z) <= labeled.halfSize.z + margin
        }
    }

    /// Whether the straight segment from a supply to a spot passes through a wall, door, window, or piece of
    /// furniture. Crossings within a few centimeters of either end are the vent's own mounting surface or the
    /// surface the spot sits on, not an obstruction. Task 143 (store audit pass 12): nor is a piece of furniture
    /// that holds the vent itself (a register set into a cabinet's toe kick or a window seat): its air leaves that box,
    /// as the airflow picture has it (`AirflowSpace.isHiddenByClosedBody`).
    func lineFromSupply(_ supply: SIMD3<Float>, to point: SIMD3<Float>, supportingObjectID: UUID?) -> PlacementLineOfSight {
        let length = simd_distance(supply, point)
        guard length > 2 * Self.endTolerance else { return .clear }
        let direction = (point - supply) / length
        let start = supply + direction * Self.endTolerance
        let end = point - direction * Self.endTolerance
        // RoomPlan's wall runs across its doors, windows and openings, so a crossing of the wall where the line also
        // passes through one of them is that one's to judge: an open one lets the line through, a closed one blocks it.
        let throughOpenings = openings.compactMap { opening in
            SpatialMath.segmentIntersection(from: start, to: end, rectangleCorners: opening.corners).map { (opening, $0) }
        }
        for corners in wallCorners {
            guard let crossing = SpatialMath.segmentIntersection(from: start, to: end, rectangleCorners: corners) else { continue }
            if throughOpenings.contains(where: { simd_distance($0.1, crossing) <= Self.openingInWallMeters }) { continue }
            return .blocked(by: "a wall")
        }
        for (opening, _) in throughOpenings where opening.isOpen != true {
            return .blocked(by: opening.label)
        }
        for labeled in objects where labeled.object.id != supportingObjectID && !Self.holds(labeled, supply) {
            if PlacementObjectGeometry.segmentEntersBox(from: start, to: end, object: labeled) {
                return .blocked(by: labeled.label)
            }
        }
        return .clear
    }

    private static let endTolerance: Float = 0.03
    /// A door or window sits a few centimeters off its wall's plane; a slanted line crosses the two this far apart.
    private static let openingInWallMeters: Float = 0.3

    /// The vent lies inside the object's box, or within `AirflowConstants.ventInsideObjectToleranceMeters` of it.
    private static func holds(_ labeled: PlacementLabeledObject, _ vent: SIMD3<Float>) -> Bool {
        guard let local = labeled.local(vent) else { return false }
        return all(simd_abs(local) .<= labeled.halfSize + AirflowConstants.ventInsideObjectToleranceMeters)
    }
}

/// Object boxes in their own frame. RoomPlan objects stand upright (rotated about world Y only), so their top face
/// is the local +Y face.
enum PlacementObjectGeometry {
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
    static func segmentEntersBox(from a: SIMD3<Float>, to b: SIMD3<Float>, object: PlacementLabeledObject) -> Bool {
        guard let localA = object.local(a), let localB = object.local(b) else { return false }
        let half = object.halfSize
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
