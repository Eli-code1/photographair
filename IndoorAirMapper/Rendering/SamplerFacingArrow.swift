import IndoorAirMapperCore
import RealityKit
import UIKit
import simd

/// A flat arrow on the surface in front of a sampler, pointing the way its front faces, with the
/// word "Front" lying at its tip. Shape and word carry the meaning, so it never depends on color
/// alone, and lying flat it reads in the top view and in the 3D view.
///
/// Built along local +Z from `start`, in the local XZ plane at `surfaceY`: put it in a rig that is
/// world upright and turned to the sampler's facing. A dark outline around it keeps it visible on
/// the grey floor and on a light table top. A filled arrow (the best spot, a selected or saved
/// sampler) has the color inside the outline; an outlined one (the other spots) is light inside.
@MainActor
enum SamplerFacingArrow {
    static let name = "facingArrow"
    static let frontWord = "Front"
    static let frontLabelName = "facingFrontLabel"
    static let outlineColor = UIColor(white: 0.08, alpha: 1)
    private static let hollowColor = UIColor(white: 0.97, alpha: 1)

    struct Style {
        var color: UIColor
        var filled: Bool
        var shaftWidth: Float
        var length: Float
        var outlineWidth: Float = SamplerFacingArrow.outlineWidth
        var wordHeight: Float = SamplerFacingArrow.wordHeight

        /// Wide enough to read as an arrow in the framed view of an 8 by 6 m room: at least
        /// 0.05 of a stand's height (about 1.2 m), so at least 6 cm.
        static func filled(_ color: UIColor) -> Style {
            let review = SamplerFacingArrowSize.inReview(footprint: 0)
            return Style(color: color, filled: true, shaftWidth: review.shaftWidth, length: review.length,
                         outlineWidth: review.outlineWidth, wordHeight: review.wordHeight)
        }
        static func outlined(_ color: UIColor) -> Style { Style(color: color, filled: false, shaftWidth: 0.07, length: 0.65) }
        /// The second arrow at the device on a stand.
        static func small(_ color: UIColor) -> Style { Style(color: color, filled: true, shaftWidth: 0.06, length: 0.3) }
        /// Task 147: in the camera, sized to the device (`SamplerFacingArrowSize.inTheCamera`).
        static func inTheCamera(_ color: UIColor, size: SamplerFacingArrowSize) -> Style {
            Style(color: color, filled: true, shaftWidth: size.shaftWidth, length: size.length, outlineWidth: size.outlineWidth, wordHeight: size.wordHeight)
        }
    }

    private static let headLengthShare: Float = 0.35
    /// The arrow starts just outside the sampler's footprint, so the sampler never hides it.
    static func start(footprint: Float) -> Float { SamplerFacingArrowSize.inReview(footprint: footprint).start }
    private static let headWidthFactor: Float = 2.6
    private static let thickness: Float = 0.004
    private static let outlineWidth: Float = SamplerFacingArrowSize.inReview(footprint: 0).outlineWidth
    private static let lift = RenderStyle.aboveSurfaceMeters
    private static let wordHeight: Float = SamplerFacingArrowSize.inReview(footprint: 0).wordHeight

    /// The point in the middle of the arrow, in the rig's coordinates, for tests that read its pixels.
    static func middle(start: Float, surfaceY: Float, style: Style) -> SIMD3<Float> {
        SIMD3(0, surfaceY + lift, start + style.length / 2)
    }

    static func make(start: Float, surfaceY: Float, style: Style, showsWord: Bool = true) -> Entity {
        let root = Entity()
        root.name = name
        // The outline is the same arrow grown by the outline width, just below the fill.
        let outline = style.outlineWidth
        root.addChild(shape(start: start - outline, y: surfaceY + lift, width: style.shaftWidth + 2 * outline,
                            headWidth: style.shaftWidth * headWidthFactor + 3 * outline,
                            length: style.length + 2 * outline, color: outlineColor, headLengthOf: style.length))
        root.addChild(shape(start: start, y: surfaceY + lift + 0.002, width: style.shaftWidth, headWidth: style.shaftWidth * headWidthFactor,
                            length: style.length, color: style.filled ? style.color : hollowColor, headLengthOf: style.length))
        // Task b112: drawn over the room's see-through parts, as the labels are. A suggested spot by the demo's
        // window lay behind the window's soft blue pane from the usual camera (b108 filled the closed pane), and its
        // arrow showed at 1.3 to 1 against the floor instead of 3 to 1. The outline goes first, the fill on top, both
        // under the labels (`RenderStyle.label`: 10 and 11) and after the panes and vent plates (0 to 2).
        for (order, part) in root.children.prefix(2).enumerated() {
            onTop(part, order: drawOrder + Int32(order))
        }
        if showsWord {
            let label = RenderStyle.label(frontWord, textHeight: style.wordHeight, drawsOnTop: true)
            // At the tip, just above the floor, so it reads as part of the arrow.
            label.position = SIMD3(0, surfaceY + lift + style.wordHeight * 0.6, start + style.length + style.wordHeight * 1.2)
            label.name = frontLabelName
            root.addChild(label)
        }
        return root
    }

    /// The arrow's place in `RenderStyle.overlaySortGroup`: its outline, then its fill one above.
    static let drawOrder: Int32 = 6

    /// Every model under `entity` ignores depth and takes `order` in the overlay group.
    private static func onTop(_ entity: Entity, order: Int32) {
        for child in entity.children {
            guard let model = child as? ModelEntity else { continue }
            model.model?.materials = model.model?.materials.map { material in
                guard var unlit = material as? UnlitMaterial else { return material }
                unlit.readsDepth = false
                return unlit
            } ?? []
            model.components.set(ModelSortGroupComponent(group: RenderStyle.overlaySortGroup, order: order))
        }
    }

    /// Shaft and head of one arrow. The head keeps the length share of the drawn arrow, so the
    /// outline's head lines up with the fill's.
    private static func shape(start: Float, y: Float, width: Float, headWidth: Float, length: Float, color: UIColor, headLengthOf drawnLength: Float) -> Entity {
        let entity = Entity()
        let material = RenderStyle.unlit(color)
        let headLength = drawnLength * headLengthShare + (length - drawnLength)
        let shaftLength = max(length - headLength, 0.01)
        let shaft = ModelEntity(mesh: .generateBox(width: width, height: thickness, depth: shaftLength), materials: [material])
        shaft.position = SIMD3(0, y, start + shaftLength / 2)
        entity.addChild(shaft)
        if let mesh = SamplerModelFactory.flatWedge(length: headLength, width: headWidth) {
            let head = ModelEntity(mesh: mesh, materials: [material])
            head.position = SIMD3(0, y + thickness / 2, start + shaftLength)
            entity.addChild(head)
        }
        return entity
    }

    /// Turns every "Front" word under `root` to face the screen squarely, upright on screen, as
    /// the review's other labels do (a billboard spins in the top view).
    static func orientWords(in root: Entity, cameraRotation: simd_quatf) {
        var stack = [root]
        while let entity = stack.popLast() {
            if entity.name == frontLabelName {
                entity.components.remove(BillboardComponent.self)
                entity.setOrientation(cameraRotation, relativeTo: nil)
            }
            stack.append(contentsOf: entity.children)
        }
    }
}
