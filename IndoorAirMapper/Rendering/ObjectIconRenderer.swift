import RealityKit
import UIKit
import simd
import IndoorAirMapperCore

/// Icon plates for RoomPlan-detected objects: a tinted disc with the object's SF Symbol and its
/// name, on the same dark plate as the marker labels. Each symbol is drawn into a texture once and
/// the texture is reused for every object of that kind.
@MainActor
enum ObjectIconRenderer {
    private static var symbolTextures: [String: TextureResource] = [:]
    private static let texturePixels: CGFloat = 128

    /// Named `AnnotationMarkerFactory.labelName`, so the review turns it to face the screen (flat
    /// and upright in the top view) exactly like the marker labels.
    static func iconLabel(_ presentation: RoomObjectPresentation, textHeight: Float = 0.055) -> Entity {
        let mesh = MeshResource.generateText(
            presentation.displayName,
            extrusionDepth: 0.001,
            font: .systemFont(ofSize: CGFloat(textHeight), weight: .semibold),
            containerFrame: .zero,
            alignment: .left,
            lineBreakMode: .byTruncatingTail
        )
        let textBounds = mesh.bounds
        let iconSide = textHeight * 1.5
        let gap = textHeight * 0.35
        let padding = textHeight * 0.4
        let contentWidth = iconSide + gap + textBounds.extents.x
        let left = -contentWidth / 2

        let label = Entity()
        label.name = AnnotationMarkerFactory.labelName

        let plate = ModelEntity(
            mesh: .generatePlane(width: contentWidth + padding * 2, height: iconSide + padding, cornerRadius: padding / 2),
            materials: [RenderStyle.unlit(UIColor(white: 0.08, alpha: 1), opacity: 0.72)]
        )
        label.addChild(plate)

        let disc = ModelEntity(mesh: .generatePlane(width: iconSide, height: iconSide, cornerRadius: iconSide / 2), materials: [RenderStyle.unlit(SamplerModelFactory.color(presentation.colorHex))])
        disc.position = SIMD3<Float>(left + iconSide / 2, 0, 0.001)
        label.addChild(disc)

        if let texture = symbolTexture(presentation.symbolName) {
            var material = UnlitMaterial()
            material.color = .init(tint: .white, texture: .init(texture))
            material.blending = .transparent(opacity: .init(floatLiteral: 1))
            let symbol = ModelEntity(mesh: .generatePlane(width: iconSide * 0.72, height: iconSide * 0.72), materials: [material])
            symbol.position = SIMD3<Float>(left + iconSide / 2, 0, 0.002)
            label.addChild(symbol)
        }

        let text = ModelEntity(mesh: mesh, materials: [RenderStyle.unlit(.white)])
        text.position = SIMD3<Float>(left + iconSide + gap - textBounds.min.x, -textBounds.center.y, 0.002)
        label.addChild(text)
        // Below sampler labels in the shared draw order, so a plate never covers a sampler's ID.
        for (order, child) in label.children.enumerated() {
            child.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: Int32(1 + order)))
        }
        return label
    }

    /// White symbol on a clear square, fitted with its aspect ratio kept. Nil if the symbol does not
    /// exist on this OS, which the DEBUG symbol check test guards against.
    static func symbolTexture(_ name: String) -> TextureResource? {
        if let cached = symbolTextures[name] { return cached }
        let configuration = UIImage.SymbolConfiguration(pointSize: texturePixels * 0.7, weight: .semibold)
        guard let symbol = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
        let side = texturePixels
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let fit = min(side / symbol.size.width, side / symbol.size.height) * 0.92
            let size = CGSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
            symbol.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        guard let cgImage = image.cgImage, let texture = try? TextureResource(image: cgImage, options: .init(semantic: .color)) else { return nil }
        symbolTextures[name] = texture
        return texture
    }
}
