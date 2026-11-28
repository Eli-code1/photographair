import Foundation
import simd

/// The physical size of a sampler seen from above. These are the instruments' dimensions, not placement guidance.
public struct PlacementSamplerFootprint: Codable, Equatable, Sendable {
    public var samplerKind: String?
    public var widthMeters: Double
    public var depthMeters: Double

    public init(samplerKind: String?, widthMeters: Double, depthMeters: Double) {
        self.samplerKind = samplerKind
        self.widthMeters = widthMeters
        self.depthMeters = depthMeters
    }

    /// From `SamplerDimensions`, the one place the samplers' sizes live.
    public static let known: [PlacementSamplerFootprint] = SamplerDimensions.all.map {
        PlacementSamplerFootprint(samplerKind: $0.samplerType, widthMeters: $0.widthMeters, depthMeters: $0.depthMeters)
    }

    /// The matching known footprint. An unknown or missing type gets a square of the longest known side, so every
    /// spot offered can physically hold any of the lab's samplers.
    public static func forKind(_ kind: String?) -> PlacementSamplerFootprint {
        if let entry = SamplerDimensions.entry(for: kind) {
            return PlacementSamplerFootprint(samplerKind: entry.samplerType, widthMeters: entry.widthMeters, depthMeters: entry.depthMeters)
        }
        let side = known.map { max($0.widthMeters, $0.depthMeters) }.max() ?? SamplerDimensions.aerosolSense.depthMeters
        return PlacementSamplerFootprint(samplerKind: nil, widthMeters: side, depthMeters: side)
    }

    /// Space left on each side so the unit does not sit exactly on an edge. A measuring tolerance, not a rule.
    static let marginMeters: Double = 0.02

    var longSide: Float { Float(max(widthMeters, depthMeters)) }
    var shortSide: Float { Float(min(widthMeters, depthMeters)) }
    /// Half the diagonal plus the margin: the unit fits at any rotation within this radius.
    var clearanceRadiusMeters: Float {
        Float((widthMeters * widthMeters + depthMeters * depthMeters).squareRoot() / 2 + Self.marginMeters)
    }
}

/// A spot where the sampler physically fits: on a level top of furniture, or on the floor.
struct PlacementCandidate: Sendable {
    /// Center of the sampler's base, on the surface, in ARKit world meters.
    let position: SIMD3<Float>
    let surfaceHeightAboveFloorMeters: Double
    /// Nil for the floor.
    let supportingObject: PlacementLabeledObject?
}

/// Generates physically possible spots and picks a spread-out subset for the language model. It never ranks them.
enum PlacementCandidateGenerator {
    /// Apple's on-device model has a context of about 4,096 tokens. One candidate's facts take about 100 to 150
    /// tokens in a furnished room, the room facts and instructions about 400, and the answer needs room too.
    static let maximumCandidateCount = 8

    /// RoomPlan categories whose box top is a rigid, flat top that holds objects. Seats, beds, and appliances are
    /// left out because the top of their box is a cushion, a backrest, a cooking surface, or not flat.
    static let surfaceCategories: Set<String> = ["table", "storage", "desk", "counter", "shelf", "cabinet"]

    static let surfaceGridSpacingMeters: Float = 0.25
    static let floorGridSpacingMeters: Float = 0.5
    /// A point this far above a top that lies inside another object means something already sits there.
    static let coveredCheckHeightMeters: Float = 0.05

    /// `floorClearanceRadius` widens the clear circle a floor spot needs, for example for a stand's feet.
    static func allCandidates(in room: PlacementGeometry, footprint: PlacementSamplerFootprint, floorClearanceRadius: Float = 0) -> [PlacementCandidate] {
        let spots = room.objects.flatMap { surfaceCandidates(on: $0, in: room, footprint: footprint) }
            + floorCandidates(in: room, radius: max(footprint.clearanceRadiusMeters, floorClearanceRadius))
        // A placed sampler already occupies its spot. Its size is not stored, so it is taken to be the same size as
        // the unit being placed: two units closer than two clearance radii would overlap.
        let occupied = 2 * footprint.clearanceRadiusMeters
        return spots.filter { spot in room.samplers.allSatisfy { simd_distance($0, spot.position) >= occupied } }
    }

    /// One spot per surface first (the floor first, then furniture in scan order), each the spot closest to the
    /// middle of that surface. Remaining places go to the spot farthest from everything already picked, so the
    /// list covers the room. Ties break by position, so the same room always gives the same list.
    static func select(in room: PlacementGeometry, footprint: PlacementSamplerFootprint, maximumCount: Int = maximumCandidateCount) -> [PlacementCandidate] {
        let all = allCandidates(in: room, footprint: footprint)
        let surfaces: [UUID?] = [nil] + room.objects.map { Optional($0.object.id) }
        var chosen: [PlacementCandidate] = []
        var chosenIndices = Set<Int>()
        for surface in surfaces where chosen.count < maximumCount {
            let indices = all.indices.filter { all[$0].supportingObject?.object.id == surface }
            guard !indices.isEmpty else { continue }
            let center = indices.reduce(SIMD3<Float>(0, 0, 0)) { $0 + all[$1].position } / Float(indices.count)
            if let pick = indices.min(by: { ordered(all[$0].position, all[$1].position, from: center) }) {
                chosen.append(all[pick])
                chosenIndices.insert(pick)
            }
        }
        while chosen.count < maximumCount {
            let remaining = all.indices.filter { !chosenIndices.contains($0) }
            let scored = remaining.map { index in
                (index, chosen.map { simd_distance($0.position, all[index].position) }.min() ?? .greatestFiniteMagnitude)
            }
            guard let best = scored.max(by: { lhs, rhs in
                lhs.1 != rhs.1 ? lhs.1 < rhs.1 : isBefore(all[rhs.0].position, all[lhs.0].position)
            }), best.1 > 0 else { break }
            chosen.append(all[best.0])
            chosenIndices.insert(best.0)
        }
        return chosen.sorted { isBefore($0.position, $1.position) }
    }

    private static func ordered(_ a: SIMD3<Float>, _ b: SIMD3<Float>, from center: SIMD3<Float>) -> Bool {
        let da = simd_distance(a, center)
        let db = simd_distance(b, center)
        return da != db ? da < db : isBefore(a, b)
    }

    static func isBefore(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        if a.x != b.x { return a.x < b.x }
        if a.z != b.z { return a.z < b.z }
        return a.y < b.y
    }

    private static func surfaceCandidates(on labeled: PlacementLabeledObject, in room: PlacementGeometry, footprint: PlacementSamplerFootprint) -> [PlacementCandidate] {
        let object = labeled.object
        guard surfaceCategories.contains(object.category.lowercased()), PlacementObjectGeometry.isUpright(object) else { return [] }
        let size = simd_abs(object.dimensions.simd)
        guard SpatialMath.isFinite(size) else { return [] }
        let margin = Float(PlacementSamplerFootprint.marginMeters)
        // The unit may be turned to fit: its long side along the top's long side.
        let topLong = max(size.x, size.z)
        let topShort = min(size.x, size.z)
        guard topLong >= footprint.longSide + 2 * margin, topShort >= footprint.shortSide + 2 * margin else { return [] }
        let xAlongLong = size.x >= size.z
        let insetX = (xAlongLong ? footprint.longSide : footprint.shortSide) / 2 + margin
        let insetZ = (xAlongLong ? footprint.shortSide : footprint.longSide) / 2 + margin
        let xs = PlacementFootprint.centeredSteps(from: -size.x / 2 + insetX, to: size.x / 2 - insetX, spacing: surfaceGridSpacingMeters)
        let zs = PlacementFootprint.centeredSteps(from: -size.z / 2 + insetZ, to: size.z / 2 - insetZ, spacing: surfaceGridSpacingMeters)
        // Task 143 (store audit pass 12): a top saved with a size no furniture has gives no spots, not millions.
        guard xs.count * zs.count <= PlacementFootprint.maximumGridPoints else { return [] }
        let matrix = object.transform.simdMatrix
        var spots: [PlacementCandidate] = []
        for x in xs {
            for z in zs {
                let top = matrix * SIMD4<Float>(x, size.y / 2, z, 1)
                let point = SIMD3<Float>(top.x, top.y, top.z)
                // Furniture that the scan saw through a door or behind a wall is not in this room.
                guard SpatialMath.isFinite(point), room.isInsideWalls(point),
                      !room.isInsideObject(point + SIMD3(0, coveredCheckHeightMeters, 0), excluding: object.id) else { continue }
                spots.append(PlacementCandidate(position: point, surfaceHeightAboveFloorMeters: Double(point.y - room.floorY), supportingObject: labeled))
            }
        }
        return spots
    }

    /// Floor spots where the whole unit stays on the scanned floor and inside the walls, clear of every wall
    /// and furniture footprint.
    private static func floorCandidates(in room: PlacementGeometry, radius: Float) -> [PlacementCandidate] {
        guard let outline = room.footprint else { return [] }
        return outline.gridPoints(spacing: floorGridSpacingMeters).compactMap { flat in
            let point = SIMD3<Float>(flat.x, room.floorY, flat.y)
            guard let edge = outline.edgeDistance(flat), edge >= radius, room.isInsideWalls(point),
                  (room.nearestWallDistance(point) ?? .greatestFiniteMagnitude) >= radius,
                  !room.isOverObjectFootprint(point, margin: radius) else { return nil }
            return PlacementCandidate(position: point, surfaceHeightAboveFloorMeters: 0, supportingObject: nil)
        }
    }
}
