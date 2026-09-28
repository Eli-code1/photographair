import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Draws an Estimated Air Movement estimate for the review scene. Everything that decides what is
/// drawn (seeds, directions, counts, thinning) lives in the package; this only turns arrows and
/// pathways into meshes, and never labels them with a number (spec §66, §67).
///
/// Each pathway is one mesh, one entity, so a room at More detail stays smooth: the old drawing used
/// one entity per segment and per arrow head.
@MainActor
enum AirflowRenderer {
    private static let arrowLengthMeters: Float = 0.5
    private static let arrowShaftRadius: Float = 0.014
    private static let arrowHeadHeight: Float = 0.12
    private static let arrowHeadRadius: Float = 0.04
    private static let pathwayRadius: Float = 0.008
    private static let pathwayHeadHeight: Float = 0.08
    private static let pathwayHeadRadius: Float = 0.028
    /// Streamlines are sampled every 0.1 m. Every second point still reads as a smooth curve.
    private static let pathwayPointStride = 2
    /// Arrow heads sit at this regular spacing along a pathway, and one at its end.
    private static let pathwayHeadSpacingMeters: Float = 0.6
    /// A pathway fades toward its end in these steps, one material each.
    private static let fadeOpacities: [Float] = [1, 0.75, 0.5, 0.3]
    /// Pathways into returns and exhausts take a light tint of their vent's color family, so the kind of
    /// pathway reads at a glance while it is still never mistaken for the vent marker itself (spec §57).
    private static let returnPathway = UIColor(red: 1.00, green: 0.55, blue: 0.45, alpha: 1)
    private static let exhaustPathway = UIColor(red: 0.80, green: 0.62, blue: 1.00, alpha: 1)
    /// The room-wide direction arrows: all one muted color, so they sit behind the pathways in the picture.
    private static let gridArrow = UIColor(red: 0.55, green: 0.78, blue: 0.80, alpha: 1)
    private static let gridArrowOpacity: Float = 0.8
    private static let gridArrowShaftRadius: Float = 0.006
    private static let gridArrowHeadHeight: Float = 0.07
    private static let gridArrowHeadRadius: Float = 0.022

    static func entities(for estimate: AirflowEstimate) -> [Entity] {
        var entities: [Entity] = []
        let arrowMaterials: [any RealityKit.Material] = [RenderStyle.unlit(RenderStyle.airflow)]
        for arrow in estimate.arrows {
            let origin = arrow.origin.simd
            let direction = arrow.direction.simd
            guard simd_length(direction) > 1e-4, isFinite(origin) else { continue }
            let tip = origin + simd_normalize(direction) * arrowLengthMeters
            var builder = AirflowMeshBuilder()
            builder.addTube(through: [origin, tip - simd_normalize(direction) * arrowHeadHeight], radius: arrowShaftRadius) { _ in 0 }
            builder.addCone(tip: tip, direction: direction, height: arrowHeadHeight, radius: arrowHeadRadius, material: 0)
            guard let entity = builder.modelEntity(materials: arrowMaterials) else { continue }
            entity.name = "arrow-\(arrow.hvacID.uuidString)"
            entities.append(entity)
        }

        let materials: [AirflowArrowKind: [any RealityKit.Material]] = [
            .supplyDischarge: fadingMaterials(RenderStyle.airflow),
            .returnIntake: fadingMaterials(returnPathway),
            .exhaustIntake: fadingMaterials(exhaustPathway),
        ]
        for streamline in estimate.streamlines {
            let points = sampled(streamline.points.map(\.simd))
            // Files written before pathways had a kind hold only supply pathways.
            let kind = streamline.kind ?? .supplyDischarge
            guard points.count >= 2, let entity = pathwayEntity(points, materials: materials[kind] ?? []) else { continue }
            entity.name = "streamline-\(streamline.sourceHVACID.uuidString)"
            entities.append(entity)
        }
        if let gridArrows = estimate.gridArrows, let entity = gridArrowEntity(gridArrows) {
            entity.name = "gridArrows"
            entities.append(entity)
        }
        return entities
    }

    /// Every direction arrow in one mesh: the layer can hold a hundred or more, and each has the same
    /// length from the package, so only its direction differs.
    private static func gridArrowEntity(_ arrows: [AirflowGridArrow]) -> ModelEntity? {
        var builder = AirflowMeshBuilder()
        let length = AirflowConstants.directionArrowLengthMeters
        for arrow in arrows {
            let origin = arrow.origin.simd
            let direction = arrow.direction.simd
            guard isFinite(origin), simd_length(direction) > 1e-4 else { continue }
            let unit = simd_normalize(direction)
            let tip = origin + unit * length
            builder.addTube(through: [origin, tip - unit * gridArrowHeadHeight], radius: gridArrowShaftRadius) { _ in 0 }
            builder.addCone(tip: tip, direction: unit, height: gridArrowHeadHeight, radius: gridArrowHeadRadius, material: 0)
        }
        return builder.modelEntity(materials: [RenderStyle.unlit(gridArrow, opacity: gridArrowOpacity)])
    }

    /// The pathways the scene actually draws: those with at least two distinct finite points.
    static func drawnPathwayCount(_ estimate: AirflowEstimate) -> Int {
        estimate.streamlines.filter { sampled($0.points.map(\.simd)).count >= 2 }.count
    }

    private static func fadingMaterials(_ color: UIColor) -> [any RealityKit.Material] {
        fadeOpacities.map { RenderStyle.unlit(color, opacity: $0) }
    }

    /// One tube along the whole pathway, fading in steps toward its end, with arrow heads at a regular
    /// spacing so the direction reads from anywhere along it.
    private static func pathwayEntity(_ points: [SIMD3<Float>], materials: [any RealityKit.Material]) -> ModelEntity? {
        var lengths: [Float] = [0]
        for index in 1..<points.count {
            lengths.append(lengths[index - 1] + simd_distance(points[index - 1], points[index]))
        }
        guard let total = lengths.last, total > 1e-4 else { return nil }
        func band(atLength length: Float) -> UInt32 {
            UInt32(min(fadeOpacities.count - 1, Int(length / total * Float(fadeOpacities.count))))
        }

        var builder = AirflowMeshBuilder()
        builder.addTube(through: points, radius: pathwayRadius) { band(atLength: (lengths[$0] + lengths[$0 + 1]) / 2) }
        var nextHead = pathwayHeadSpacingMeters
        for index in 1..<points.count {
            let segment = points[index] - points[index - 1]
            let isLast = index == points.count - 1
            while nextHead <= lengths[index], nextHead < total {
                let fraction = (nextHead - lengths[index - 1]) / max(lengths[index] - lengths[index - 1], 1e-6)
                builder.addCone(tip: points[index - 1] + segment * fraction, direction: segment, height: pathwayHeadHeight, radius: pathwayHeadRadius, material: band(atLength: nextHead))
                nextHead += pathwayHeadSpacingMeters
            }
            if isLast {
                builder.addCone(tip: points[index], direction: segment, height: pathwayHeadHeight, radius: pathwayHeadRadius, material: band(atLength: total))
            }
        }
        return builder.modelEntity(materials: materials)
    }

    private static func sampled(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let finite = points.filter(isFinite)
        guard let last = finite.last else { return [] }
        var result = stride(from: 0, to: finite.count, by: pathwayPointStride).map { finite[$0] }
        if result.last != last { result.append(last) }
        // Repeated points have no direction to draw between them.
        var distinct: [SIMD3<Float>] = []
        for point in result where distinct.last.map({ simd_distance($0, point) > 1e-4 }) ?? true {
            distinct.append(point)
        }
        return distinct
    }

    private static func isFinite(_ point: SIMD3<Float>) -> Bool {
        point.x.isFinite && point.y.isFinite && point.z.isFinite
    }
}
