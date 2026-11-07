import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Task b89: the zones where the CO2 sensor shouldn't go, drawn in the camera only while the sensor is placed.
/// Soft see-through amber shapes around seats and beds, windows and doors, and supply vents, each exactly the
/// zone the check counts (`MonitorPlacementZones` in the package), and a faint stripe in the app's tint along the
/// walls at head height. The zone the aim sits in, or the stripe when the aim is too high or too low, is drawn
/// a little stronger. A handful of simple meshes, built once per placing visit; the aim only swaps materials.
@MainActor
enum SensorZoneRenderer {
    static let rootName = "sensorZones"
    private static let zonePrefix = "sensorZone-"
    private static let stripName = "sensorZoneHeadHeight"

    /// Unlit, like the opening highlight, so the light of the room never washes it out.
    private static let softOpacity: Float = 0.14
    private static let strongOpacity: Float = 0.34
    private static let softStripOpacity: Float = 0.16
    private static let strongStripOpacity: Float = 0.36
    /// The stripe stands a little proud of the wall so it shows from either side.
    private static let stripDepth: Float = 0.03

    static func root(for zones: MonitorPlacementZones) -> Entity {
        let root = Entity()
        root.name = rootName
        for zone in zones.zones {
            guard let mesh = mesh(for: zone.shape) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [zoneMaterial(strong: false)])
            entity.name = zonePrefix + zone.id.uuidString
            switch zone.shape {
            case .grownBox(let transform, _, _):
                entity.transform = Transform(matrix: transform.simdMatrix)
            case .grownBall(let center, _, _):
                entity.position = center
            }
            root.addChild(entity)
        }
        for strip in zones.band?.strips ?? [] where strip.width > 0 && strip.height > 0 {
            let entity = ModelEntity(mesh: .generateBox(width: strip.width, height: strip.height, depth: stripDepth),
                                     materials: [stripMaterial(strong: false)])
            entity.name = stripName
            entity.transform = Transform(matrix: strip.transform.simdMatrix)
            root.addChild(entity)
        }
        return root
    }

    /// The zone of the first advice and the stripe for height get the stronger look; the rest go back to soft.
    static func apply(_ aim: MonitorAim?, to root: Entity) {
        let strongID = aim?.strongZoneID.map { zonePrefix + $0.uuidString }
        let bandIsStrong = aim?.bandIsStrong ?? false
        for child in root.children {
            guard let model = child as? ModelEntity else { continue }
            if child.name == stripName {
                model.model?.materials = [stripMaterial(strong: bandIsStrong)]
            } else {
                model.model?.materials = [zoneMaterial(strong: child.name == strongID)]
            }
        }
    }

    /// The box grown by its reach with its edges rounded by it (RealityKit's rounded box), or the ball.
    private static func mesh(for shape: MonitorPlacementZone.Shape) -> MeshResource? {
        switch shape {
        case .grownBox(_, let size, let reach):
            let grow = Float(reach)
            let outer = abs(size) + SIMD3(repeating: grow * 2)
            guard grow > 0, outer.x.isFinite, outer.y.isFinite, outer.z.isFinite else { return nil }
            return .generateBox(size: outer, cornerRadius: grow)
        case .grownBall(_, let core, let reach):
            let radius = Float(core + reach)
            guard radius > 0, radius.isFinite else { return nil }
            return .generateSphere(radius: radius)
        }
    }

    private static func zoneMaterial(strong: Bool) -> UnlitMaterial {
        RenderStyle.unlit(RenderStyle.sensorZone, opacity: strong ? strongOpacity : softOpacity)
    }

    private static func stripMaterial(strong: Bool) -> UnlitMaterial {
        RenderStyle.unlit(RenderStyle.selectedOpening, opacity: strong ? strongStripOpacity : softStripOpacity)
    }
}
