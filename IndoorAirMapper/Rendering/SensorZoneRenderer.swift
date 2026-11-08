import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Task b91: where the CO2 sensor can go, drawn in the camera only while the sensor is placed. A calm, flat green
/// patch lies on each part of a table, desk, nightstand or dresser top that passes every rule
/// (`MonitorPlacementSpots` in the package, sampled with the same check the aim marker runs); the best patch is a
/// little stronger. When no top passes, the one marked spot is drawn the same as the best. Before task b91 this
/// drew amber zones around what to keep away from and a head-height stripe; neither is drawn now. Fix round 1: one
/// entity per top, its one mesh made from the package's drawing (`MonitorSpotDrawing`, tested there: facing up, 2 cm
/// above the top), with the soft and the strong material per triangle. No glow, no animation, and the aim changes
/// nothing here.
@MainActor
enum SensorZoneRenderer {
    static let rootName = "sensorSpots"
    static let spotPrefix = "sensorSpot-"

    /// Unlit, like the opening highlight, so the light of the room never washes it out. About what the amber
    /// zones showed from outside (0.15 soft, 0.34 for the aimed one).
    private static let softOpacity: Float = 0.2
    private static let strongOpacity: Float = 0.34

    static func root(for zones: MonitorPlacementZones) -> Entity {
        let root = Entity()
        root.name = rootName
        let materials: [any RealityKit.Material] = [material(opacity: softOpacity), material(opacity: strongOpacity)]
        for drawing in zones.spots.drawings {
            guard let mesh = mesh(for: drawing) else { continue }
            let entity = ModelEntity(mesh: mesh, materials: materials)
            entity.name = spotPrefix + (drawing.objectID?.uuidString ?? "floor")
            root.addChild(entity)
        }
        return root
    }

    /// The drawing's positions are in the room's scan, so the entity stays at the root's origin.
    private static func mesh(for drawing: MonitorSpotDrawing) -> MeshResource? {
        guard !drawing.strong.isEmpty, drawing.triangles.count == 3 * drawing.strong.count,
              drawing.positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        var descriptor = MeshDescriptor(name: "sensorSpot")
        descriptor.positions = MeshBuffers.Positions(drawing.positions)
        descriptor.primitives = .triangles(drawing.triangles)
        // Material 0 is soft, 1 is strong.
        descriptor.materials = .perFace(drawing.strong.map { $0 ? 1 : 0 })
        return try? MeshResource.generate(from: [descriptor])
    }

    private static func material(opacity: Float) -> UnlitMaterial {
        RenderStyle.unlit(RenderStyle.sensorSpot, opacity: opacity)
    }
}
