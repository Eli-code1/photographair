import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Draws an Estimated Air Movement estimate for the review scene. Everything that decides what is
/// drawn lives in the package; this only turns arrows and pathways into meshes (spec §66, §67).
@MainActor
enum AirflowRenderer {
    private static let arrowLengthMeters: Float = 0.5
    /// Streamlines are sampled every 0.1 m; drawing every third point keeps the entity count low
    /// while the curve still reads smoothly (spec §66: a few readable streamlines).
    private static let streamlinePointStride = 3
    private static let streamlineHeadEverySegments = 6

    /// Arrows and streamlines as thin tubes with arrow heads, all in one color and never labeled
    /// with a number (spec §66, §67).
    static func entities(for estimate: AirflowEstimate) -> [Entity] {
        let material = RenderStyle.unlit(RenderStyle.airflow)
        let shaftMesh = MeshResource.generateCylinder(height: 1, radius: 0.014)
        let lineMesh = MeshResource.generateCylinder(height: 1, radius: 0.008)
        let headMesh = MeshResource.generateCone(height: 0.12, radius: 0.04)
        let smallHeadMesh = MeshResource.generateCone(height: 0.08, radius: 0.028)
        var entities: [Entity] = []

        for arrow in estimate.arrows {
            let origin = arrow.origin.simd
            let direction = arrow.direction.simd
            guard simd_length(direction) > 1e-4, origin.x.isFinite, origin.y.isFinite, origin.z.isFinite else { continue }
            let tip = origin + simd_normalize(direction) * arrowLengthMeters
            let arrowEntity = Entity()
            arrowEntity.name = "arrow-\(arrow.hvacID.uuidString)"
            if let shaft = RenderStyle.tube(from: origin, to: tip, mesh: shaftMesh, material: material) {
                arrowEntity.addChild(shaft)
            }
            arrowEntity.addChild(head(at: tip, direction: direction, mesh: headMesh, material: material))
            entities.append(arrowEntity)
        }

        for streamline in estimate.streamlines {
            let points = sampled(streamline.points.map(\.simd))
            guard points.count >= 2 else { continue }
            let line = Entity()
            line.name = "streamline-\(streamline.sourceHVACID.uuidString)"
            for index in 1..<points.count {
                let start = points[index - 1]
                let end = points[index]
                if let segment = RenderStyle.tube(from: start, to: end, mesh: lineMesh, material: material) {
                    line.addChild(segment)
                }
                let isLast = index == points.count - 1
                if (isLast || index % streamlineHeadEverySegments == 0), simd_length(end - start) > 1e-4 {
                    line.addChild(head(at: end, direction: end - start, mesh: smallHeadMesh, material: material))
                }
            }
            entities.append(line)
        }
        return entities
    }

    private static func sampled(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
        let finite = points.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        guard let last = finite.last else { return [] }
        var result = stride(from: 0, to: finite.count, by: streamlinePointStride).map { finite[$0] }
        if result.last != last { result.append(last) }
        return result
    }

    private static func head(at tip: SIMD3<Float>, direction: SIMD3<Float>, mesh: MeshResource, material: UnlitMaterial) -> ModelEntity {
        let cone = ModelEntity(mesh: mesh, materials: [material])
        cone.orientation = RenderStyle.rotation(fromYTo: direction)
        cone.position = tip
        return cone
    }
}
