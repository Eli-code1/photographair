import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Task b91: where the CO2 sensor can go, drawn in the camera only while the sensor is placed. A calm, flat green
/// patch lies on each part of a table, desk, nightstand or dresser top that passes every rule
/// (`MonitorPlacementSpots` in the package, sampled with the same check the aim marker runs); the best patch is a
/// little stronger. When no top passes, the one marked spot is drawn the same as the best. Before task b91 this
/// drew amber zones around what to keep away from and a head-height stripe; neither is drawn now. A handful of
/// thin planes, built once per placing visit: no glow, no animation, and the aim changes nothing here.
@MainActor
enum SensorZoneRenderer {
    static let rootName = "sensorSpots"
    static let spotPrefix = "sensorSpot-"

    /// Unlit, like the opening highlight, so the light of the room never washes it out. About what the amber
    /// zones showed from outside (0.15 soft, 0.34 for the aimed one).
    private static let softOpacity: Float = 0.2
    private static let strongOpacity: Float = 0.34
    /// The patch lies this far above the scanned top, so the real table's live mesh doesn't hide it or make it
    /// flicker while occlusion is on: a real top is seldom exactly where the scan put its box.
    static let liftMeters: Float = 0.02

    static func root(for zones: MonitorPlacementZones) -> Entity {
        let root = Entity()
        root.name = rootName
        let spots = zones.spots
        for patch in spots.patches {
            for (index, rectangle) in patch.rectangles.enumerated() {
                guard let entity = entity(for: rectangle, strong: patch.isBest) else { continue }
                entity.name = spotPrefix + patch.objectID.uuidString + "-\(index)"
                root.addChild(entity)
            }
        }
        if let fallback = spots.fallback, let entity = entity(for: fallback.rectangle, strong: true) {
            entity.name = spotPrefix + "best"
            root.addChild(entity)
        }
        return root
    }

    /// A flat plane facing up, turned as its top, centred on the rectangle and lifted a little.
    private static func entity(for rectangle: MonitorPlacementPatch.Rectangle, strong: Bool) -> ModelEntity? {
        guard rectangle.width > 0, rectangle.depth > 0, rectangle.width.isFinite, rectangle.depth.isFinite else { return nil }
        let entity = ModelEntity(mesh: .generatePlane(width: rectangle.width, depth: rectangle.depth),
                                 materials: [material(strong: strong)])
        entity.transform = Transform(matrix: rectangle.transform.simdMatrix)
        entity.position += SIMD3<Float>(0, liftMeters, 0)
        return entity
    }

    private static func material(strong: Bool) -> UnlitMaterial {
        RenderStyle.unlit(RenderStyle.sensorSpot, opacity: strong ? strongOpacity : softOpacity)
    }
}
