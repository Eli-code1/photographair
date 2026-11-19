import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Colors, materials, and small mesh helpers shared by the review scene and the live AR markers.
/// Plain RealityKit only, so it works in a `RealityView` and in an ARKit `ARView` alike.
@MainActor
enum RenderStyle {
    static let sampler = UIColor(red: 0.95, green: 0.55, blue: 0.10, alpha: 1)
    static let samplerAnchor = UIColor(red: 0.85, green: 0.10, blue: 0.10, alpha: 1)
    static let supply = UIColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1)
    static let returnAir = UIColor(red: 0.85, green: 0.20, blue: 0.25, alpha: 1)
    static let exhaust = UIColor(red: 0.55, green: 0.30, blue: 0.80, alpha: 1)
    static let unknownHVAC = UIColor(white: 0.45, alpha: 1)
    /// A placed CO2 sensor: a color no sampler, vent, measurement or airflow mark uses.
    static let co2Sensor = UIColor(red: 0.80, green: 0.10, blue: 0.58, alpha: 1)
    static let measurement = UIColor(red: 0.95, green: 0.85, blue: 0.10, alpha: 1)
    static let referencePoint = UIColor(red: 0.10, green: 0.65, blue: 0.35, alpha: 1)
    /// One color for every arrow and streamline, chosen to differ from all vent colors so an
    /// estimated pathway is never mistaken for an annotated vent (spec §57).
    static let airflow = UIColor(red: 0.00, green: 0.80, blue: 0.75, alpha: 1)

    /// Task b85: the door or window open in the inspector, in the app's accent color (teal).
    static let selectedOpening = UIColor(named: "AccentColor") ?? UIColor(red: 0.0, green: 0.478, blue: 0.522, alpha: 1)

    /// Task b91: where the CO2 sensor can go on a furniture top, a calm green, drawn see-through. Lighter than the aim
    /// marker's dark green, so it reads on a wooden or white top.
    static let sensorSpot = UIColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1)
    /// Task b96: the dashed line around each green patch, the same green darker, so its edge reads from across a room.
    static let sensorSpotOutline = UIColor(red: 0.06, green: 0.46, blue: 0.18, alpha: 1)

    static let wall = UIColor(white: 0.80, alpha: 1)
    static let floor = UIColor(white: 0.62, alpha: 1)
    static let door = UIColor(red: 0.55, green: 0.36, blue: 0.20, alpha: 1)
    static let window = UIColor(red: 0.55, green: 0.80, blue: 0.95, alpha: 1)
    static let opening = UIColor(white: 0.35, alpha: 1)
    static let furniture = UIColor(red: 0.78, green: 0.68, blue: 0.50, alpha: 1)

    static func hvacColor(_ type: HVACType) -> UIColor {
        switch type {
        case .supply: return supply
        case .returnAir: return returnAir
        case .exhaust: return exhaust
        case .unknown: return unknownHVAC
        }
    }

    /// Shaded material. Opacity below 1 makes it see-through so markers behind it stay visible.
    static func lit(_ color: UIColor, opacity: Float = 1) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.roughness = .init(floatLiteral: 0.9)
        material.metallic = .init(floatLiteral: 0)
        if opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        }
        return material
    }

    /// Unshaded material for markers and labels, so they read the same from every angle and light.
    static func unlit(_ color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        var material = UnlitMaterial(color: color)
        if opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        }
        return material
    }

    /// Rotation that turns the local +Y axis (the axis of RealityKit cylinders and cones) onto `direction`.
    static func rotation(fromYTo direction: SIMD3<Float>) -> simd_quatf {
        let up = SIMD3<Float>(0, 1, 0)
        let unit = simd_normalize(direction)
        // simd_quatf(from:to:) has no unique answer for opposite vectors, so pick the X axis explicitly.
        if simd_dot(up, unit) < -0.9999 {
            return simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        }
        return simd_quatf(from: up, to: unit)
    }

    /// A thin cylinder from `start` to `end`, in the coordinate space of whatever it is added to.
    /// Nil for a zero-length or non-finite segment, which has no direction to draw.
    static func tube(from start: SIMD3<Float>, to end: SIMD3<Float>, mesh: MeshResource, material: any RealityKit.Material) -> ModelEntity? {
        let offset = end - start
        let length = simd_length(offset)
        guard length.isFinite, length > 1e-4 else { return nil }
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.position = (start + end) / 2
        entity.orientation = rotation(fromYTo: offset)
        entity.scale = SIMD3<Float>(1, length, 1)
        return entity
    }

    /// Icon plates, vent plates, and sampler labels share this group so their draw order is fixed:
    /// sampler labels last, on top of everything (orders 0...9 below them, 10 and 11 for labels).
    /// How far above a surface a flat mark (ring, arrow) is drawn. The room's floor and walls are
    /// drawn 2 cm thick, centered on the surface, so a mark closer than 1 cm above it is hidden inside.
    static let aboveSurfaceMeters: Float = 0.015

    static let overlaySortGroup = ModelSortGroup(depthPass: nil)
    /// Task b112: the see-through walls and openings, first in `overlaySortGroup`.
    static let seeThroughSurfaceOrder: Int32 = -1

    /// A camera-facing text label on a dark rounded plate, centered on its own origin.
    /// `drawsOnTop` ignores depth and sorts after icon and vent plates, so a sampler's ID is never
    /// hidden behind a vent rectangle or an object's icon plate.
    static func label(_ text: String, textHeight: Float = 0.09, drawsOnTop: Bool = false) -> Entity {
        let mesh = MeshResource.generateText(
            text,
            extrusionDepth: 0.001,
            font: .systemFont(ofSize: CGFloat(textHeight), weight: .semibold),
            containerFrame: .zero,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
        let bounds = mesh.bounds
        let textEntity = ModelEntity(mesh: mesh, materials: [unlit(.white)])
        textEntity.position = SIMD3<Float>(-bounds.center.x, -bounds.center.y, 0.002)

        let padding = textHeight * 0.4
        let plate = ModelEntity(
            mesh: .generatePlane(width: bounds.extents.x + padding * 2, height: bounds.extents.y + padding, cornerRadius: padding / 2),
            materials: [unlit(UIColor(white: 0.08, alpha: 1), opacity: 0.78)]
        )

        if drawsOnTop {
            for (entity, order) in [(plate, Int32(10)), (textEntity, Int32(11))] {
                if var material = entity.model?.materials.first as? UnlitMaterial {
                    material.readsDepth = false
                    entity.model?.materials = [material]
                }
                entity.components.set(ModelSortGroupComponent(group: overlaySortGroup, order: order))
            }
        }

        let label = Entity()
        label.name = AnnotationMarkerFactory.labelName
        label.addChild(plate)
        label.addChild(textEntity)
        label.components.set(BillboardComponent())
        return label
    }
}
