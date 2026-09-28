import RealityKit
import UIKit
import simd

/// A flat arrow on the surface in front of a sampler, pointing the way its front faces, with the
/// word "Front" at its tip. Shape and word carry the meaning, so it never depends on color alone,
/// and lying flat it reads in the top view and in the 3D view.
///
/// Built along local +Z from `start`, in the local XZ plane at `surfaceY`: put it in a rig that is
/// world upright and turned to the sampler's facing.
@MainActor
enum SamplerFacingArrow {
    static let name = "facingArrow"
    static let frontWord = "Front"
    static let frontLabelName = "facingFrontLabel"

    struct Style {
        var color: UIColor
        var opacity: Float
        var shaftWidth: Float
        var length: Float

        /// The best suggested spot and every saved sampler: drawn strong.
        /// Big enough to read across a whole room from the review's framed view.
        static func strong(_ color: UIColor) -> Style { Style(color: color, opacity: 1, shaftWidth: 0.09, length: 0.8) }
        static func light(_ color: UIColor) -> Style { Style(color: color, opacity: 0.7, shaftWidth: 0.05, length: 0.6) }
    }

    private static let headLengthShare: Float = 0.35
    private static let headWidthFactor: Float = 3
    private static let thickness: Float = 0.004
    private static let lift = RenderStyle.aboveSurfaceMeters

    static func make(start: Float, surfaceY: Float, style: Style) -> Entity {
        let root = Entity()
        root.name = name
        let material = RenderStyle.unlit(style.color, opacity: style.opacity)
        let headLength = style.length * headLengthShare
        let shaftLength = style.length - headLength
        let shaft = ModelEntity(mesh: .generateBox(width: style.shaftWidth, height: thickness, depth: shaftLength), materials: [material])
        shaft.position = SIMD3(0, surfaceY + lift, start + shaftLength / 2)
        root.addChild(shaft)
        if let mesh = SamplerModelFactory.flatWedge(length: headLength, width: style.shaftWidth * headWidthFactor) {
            let head = ModelEntity(mesh: mesh, materials: [material])
            head.position = SIMD3(0, surfaceY + lift + thickness / 2, start + shaftLength)
            root.addChild(head)
        }
        let label = RenderStyle.label(frontWord, textHeight: 0.12, drawsOnTop: true)
        label.position = SIMD3(0, surfaceY + 0.1, start + style.length + 0.12)
        // Its own name, so the review does not move it apart from other labels: it belongs at the tip.
        label.name = frontLabelName
        root.addChild(label)
        return root
    }
}
