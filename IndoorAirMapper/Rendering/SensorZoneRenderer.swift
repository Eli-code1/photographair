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

    /// Unlit, like the opening highlight, so the light of the room never washes it out. Fix round 1: both faces
    /// are drawn, so a zone the iPad stands in is a light amber wash (one face in every direction), and from
    /// outside the front and the back add up to about what one face of 0.14 and 0.34 gave before
    /// (1 - (1 - 0.08)^2 = 0.15, 1 - (1 - 0.19)^2 = 0.34).
    private static let softOpacity: Float = 0.08
    private static let strongOpacity: Float = 0.19
    private static let softStripOpacity: Float = 0.16
    private static let strongStripOpacity: Float = 0.36
    /// The stripe stands 8 cm proud of the wall on each side (16 cm deep, centred on the scanned wall), so the real
    /// wall's live mesh can't hide it or make it flicker while occlusion is on (the zones' re-review 2).
    private static let stripDepth: Float = 0.16

    static func root(for zones: MonitorPlacementZones) -> Entity {
        let root = Entity()
        root.name = rootName
        for zone in zones.zones {
            guard let mesh = mesh(for: zone.drawing) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: [zoneMaterial(strong: false)])
            entity.name = zonePrefix + zone.id.uuidString
            switch zone.drawing {
            case .roundedBox(let transform, _, _):
                entity.transform = Transform(matrix: transform.simdMatrix)
            case .sphere(let center, _):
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

    /// Only the package's drawn sizes (`MonitorPlacementZone.drawing`, tested against the check): RealityKit's
    /// rounded box or a sphere.
    private static func mesh(for drawing: MonitorPlacementZone.Drawing) -> MeshResource? {
        switch drawing {
        case .roundedBox(_, let size, let cornerRadius):
            guard cornerRadius > 0, size.x.isFinite, size.y.isFinite, size.z.isFinite else { return nil }
            return .generateBox(size: size, cornerRadius: cornerRadius)
        case .sphere(_, let radius):
            guard radius > 0, radius.isFinite else { return nil }
            return .generateSphere(radius: radius)
        }
    }

    private static func zoneMaterial(strong: Bool) -> UnlitMaterial {
        var material = RenderStyle.unlit(RenderStyle.sensorZone, opacity: strong ? strongOpacity : softOpacity)
        material.faceCulling = .none
        return material
    }

    private static func stripMaterial(strong: Bool) -> UnlitMaterial {
        RenderStyle.unlit(RenderStyle.selectedOpening, opacity: strong ? strongStripOpacity : softStripOpacity)
    }
}
