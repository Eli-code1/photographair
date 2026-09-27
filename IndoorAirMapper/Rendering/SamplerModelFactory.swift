import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Builds a sampler illustration from the package's part list. Plain entities only, so the same
/// model works in the review's `RealityView`, the info sheet, and a live AR view alike.
///
/// The returned entity's origin is the base center of the device, +Y up and +Z toward its front.
/// A child named `intakeName` sits at the air intake, the point a marker attaches to.
@MainActor
enum SamplerModelFactory {
    static let intakeName = "intake"

    static func makeEntity(for description: SamplerModelDescription, scale: Float = 1) -> Entity {
        let root = Entity()
        root.name = "samplerModel.\(description.kind.rawValue)"
        let parts = Entity()
        parts.scale = SIMD3<Float>(repeating: scale)
        root.addChild(parts)

        for part in description.parts {
            let entity = ModelEntity(mesh: mesh(for: part.shape), materials: [RenderStyle.lit(color(part.colorHex))])
            entity.name = part.name
            entity.position = part.position
            if part.rotationRadians != 0, simd_length(part.rotationAxis) > 0 {
                entity.orientation = simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
            }
            parts.addChild(entity)
        }

        let intake = Entity()
        intake.name = intakeName
        intake.position = description.intakePoint * scale
        root.addChild(intake)
        return root
    }

    /// The catalog's hex colors, drawn as sRGB. A malformed color would be a catalog bug caught by
    /// its tests; gray keeps the part visible rather than dropping it.
    static func color(_ hex: String) -> UIColor {
        guard let rgb = ColorHex.rgb(hex) else { return UIColor(white: 0.5, alpha: 1) }
        return UIColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }

    private static func mesh(for shape: SamplerPartShape) -> MeshResource {
        switch shape {
        case let .box(size, cornerRadius):
            return .generateBox(size: size, cornerRadius: cornerRadius)
        case let .cylinder(radius, height):
            return .generateCylinder(height: height, radius: radius)
        case let .sphere(radius):
            return .generateSphere(radius: radius)
        }
    }
}
