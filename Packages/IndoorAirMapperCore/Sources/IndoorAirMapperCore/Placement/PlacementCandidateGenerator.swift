import Foundation
import simd

/// Produces candidate intake positions: a grid on the top of every usable surface, and a grid of free-standing
/// spots on a stand across the open floor.
enum PlacementCandidateGenerator {
    struct Output {
        var candidates: [PlacementCandidate] = []
        /// Objects that were not used as surfaces, and why. Counted alongside the spot rejections.
        var excludedObjects: [PlacementRejectionKind] = []
    }

    static func candidates(in room: PlacementRoom, intakeAboveSurfaceMeters: Double, criteria: SamplerPlacementCriteria) -> Output {
        var output = Output()
        for object in room.objects {
            switch surfaceCandidates(on: object, in: room, intakeAboveSurfaceMeters: intakeAboveSurfaceMeters, criteria: criteria) {
            case .success(let spots): output.candidates += spots
            case .failure(let exclusion): output.excludedObjects.append(exclusion.kind)
            }
        }
        output.candidates += standCandidates(in: room, criteria: criteria)
        return output
    }

    struct Exclusion: Error {
        let kind: PlacementRejectionKind
    }

    static func isSupportingCategory(_ category: String, criteria: SamplerPlacementCriteria) -> Bool {
        let allowed = Set(criteria.supportingSurfaceCategories.value.map { $0.lowercased() })
        return allowed.contains(category.lowercased())
    }

    private static func surfaceCandidates(
        on object: RoomObject,
        in room: PlacementRoom,
        intakeAboveSurfaceMeters: Double,
        criteria: SamplerPlacementCriteria
    ) -> Result<[PlacementCandidate], Exclusion> {
        guard isSupportingCategory(object.category, criteria: criteria), PlacementObjectGeometry.isUpright(object) else {
            return .failure(Exclusion(kind: .unsuitableSurface))
        }
        let size = simd_abs(object.dimensions.simd)
        let minimumSide = Float(criteria.minimumSurfaceSideMeters.value)
        guard SpatialMath.isFinite(size), size.x >= minimumSide, size.z >= minimumSide else {
            return .failure(Exclusion(kind: .surfaceTooSmall))
        }
        let spacing = Float(criteria.surfaceGridSpacingMeters.value)
        let inset = Float(criteria.surfaceEdgeInsetMeters.value)
        let xs = PlacementFootprint.centeredSteps(from: -size.x / 2 + inset, to: size.x / 2 - inset, spacing: spacing)
        let zs = PlacementFootprint.centeredSteps(from: -size.z / 2 + inset, to: size.z / 2 - inset, spacing: spacing)
        let matrix = object.transform.simdMatrix
        let intakeAbove = Float(intakeAboveSurfaceMeters)
        var spots: [PlacementCandidate] = []
        for x in xs {
            for z in zs {
                let topPoint = matrix * SIMD4<Float>(x, size.y / 2, z, 1)
                // The intake rises straight up from the surface, whatever the object's yaw.
                let intake = SIMD3<Float>(topPoint.x, topPoint.y + intakeAbove, topPoint.z)
                guard SpatialMath.isFinite(intake) else { continue }
                spots.append(PlacementCandidate(position: intake, heightAboveFloorMeters: Double(intake.y - room.floorY), supportingObject: object))
            }
        }
        return .success(spots)
    }

    private static func standCandidates(in room: PlacementRoom, criteria: SamplerPlacementCriteria) -> [PlacementCandidate] {
        guard let footprint = room.footprint else { return [] }
        let height = Float(criteria.standHeightMeters.value)
        let margin = Float(criteria.objectFootprintMarginMeters.value)
        return footprint.gridPoints(spacing: Float(criteria.standGridSpacingMeters.value)).compactMap { point in
            let intake = SIMD3<Float>(point.x, room.floorY + height, point.y)
            guard !room.isOverObjectFootprint(intake, margin: margin) else { return nil }
            return PlacementCandidate(position: intake, heightAboveFloorMeters: Double(height), supportingObject: nil)
        }
    }
}
