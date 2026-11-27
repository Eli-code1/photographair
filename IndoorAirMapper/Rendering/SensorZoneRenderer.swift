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
/// above the top), with the soft and the strong material per triangle. The fill has no glow and stays still, and
/// the aim changes nothing here.
///
/// Task b96 (the owner asked for motion): a dashed line runs slowly around the edge of each patch, like marching
/// ants, and a small dashed ring around the marked spot. One entity and one mesh per outline
/// (`MonitorSpotOutlineDrawing`, tested in the package); only its texture's offset moves (`moveOutlines`), so no
/// mesh is rebuilt while it runs. The best patch's line is the strongest, the others a little fainter.
@MainActor
enum SensorZoneRenderer {
    static let rootName = "sensorSpots"
    static let spotPrefix = "sensorSpot-"
    /// Task b96: not a `spotPrefix` name, so the patches and the outlines are counted apart.
    static let outlinePrefix = "sensorSpotOutline-"

    /// Unlit, like the opening highlight, so the light of the room never washes it out. About what the amber
    /// zones showed from outside (0.15 soft, 0.34 for the aimed one).
    /// Task 119 (audit m8): a little stronger, so it holds on light wood in a bright room (was 0.2 and 0.34); near solid
    /// with Reduce Transparency (audit m3).
    private static let softOpacity: Float = 0.25
    private static let strongOpacity: Float = 0.4
    private static let clearerOpacity: Float = 0.75
    /// Task 119 (audit S8): what was drawn and what is drawn now cross-fade over this long.
    static let fadeSeconds: Double = 0.25
    /// Task 119: an old piece fading out keeps this name start, so it isn't counted or taken for a new one.
    static let leavingPrefix = "sensorSpotLeaving-"

    /// Task 119 (audit S8): how strongly a piece is drawn now and where it is going.
    struct Fade: Component {
        var opacity: Float
        var target: Float
    }

    private static let registered: Void = { Fade.registerComponent() }()
    /// Task b96: the line is darker and much more opaque than the fill, so the edge reads from across a room.
    private static let outlineBestOpacity: Float = 0.9
    private static let outlineOtherOpacity: Float = 0.65

    static func root(for zones: MonitorPlacementZones, reduceTransparency: Bool = false, fadesIn: Bool = false) -> Entity {
        let root = Entity()
        root.name = rootName
        for (name, piece) in pieces(of: zones) {
            if let entity = entity(for: piece, named: name, reduceTransparency: reduceTransparency) {
                if fadesIn { startFade(entity, from: 0, to: 1) }
                root.addChild(entity)
            }
        }
        return root
    }

    private static func startFade(_ entity: Entity, from: Float, to: Float) {
        _ = registered
        entity.components.set(Fade(opacity: from, target: to))
        entity.components.set(OpacityComponent(opacity: from))
    }

    /// Task 119 (audit S8): every frame, new pieces fade in and old ones out (a plain fade with Reduce Motion too).
    static func fade(in root: Entity, elapsed: TimeInterval) {
        _ = registered
        for child in Array(root.children) {
            guard var fade = child.components[Fade.self] else { continue }
            let step = Float(max(elapsed, 0) / fadeSeconds)
            fade.opacity = fade.opacity < fade.target ? min(fade.target, fade.opacity + step) : max(fade.target, fade.opacity - step)
            if fade.opacity <= 0.001, fade.target == 0 {
                child.removeFromParent()
                continue
            }
            child.components.set(OpacityComponent(opacity: fade.opacity))
            if fade.opacity == fade.target {
                child.components.remove(Fade.self)
                if fade.target >= 1 { child.components.remove(OpacityComponent.self) }
            } else {
                child.components.set(fade)
            }
        }
    }

    /// Review m3 of task 108: the green moves onto each live top as the iPad measures it. Only the entities whose
    /// drawing changed are made again; the others, and the dashes' run, stay as they are. Returns how many were made.
    @discardableResult
    static func update(_ root: Entity, from old: MonitorPlacementZones, to new: MonitorPlacementZones, reduceTransparency: Bool = false) -> Int {
        let before = Dictionary(pieces(of: old), uniquingKeysWith: { first, _ in first })
        let after = pieces(of: new)
        let afterByName = Dictionary(after, uniquingKeysWith: { first, _ in first })
        // Task 119 (audit S8): a changed or gone piece fades out where it was while its new drawing fades in.
        for child in Array(root.children) where !child.name.hasPrefix(leavingPrefix)
            && (afterByName[child.name] == nil || afterByName[child.name] != before[child.name]) {
            let now = child.components[Fade.self]?.opacity ?? child.components[OpacityComponent.self]?.opacity ?? 1
            child.name = leavingPrefix + child.name
            startFade(child, from: now, to: 0)
        }
        var made = 0
        for (name, piece) in after where before[name] != piece || root.children.first(where: { $0.name == name }) == nil {
            guard let entity = entity(for: piece, named: name, reduceTransparency: reduceTransparency) else { continue }
            startFade(entity, from: 0, to: 1)
            root.addChild(entity)
            made += 1
        }
        return made
    }

    /// One drawn piece: a top's fill or one outline.
    private enum Piece: Equatable {
        case fill(MonitorSpotDrawing)
        case outline(MonitorSpotOutlineDrawing)
    }

    private static func pieces(of zones: MonitorPlacementZones) -> [(String, Piece)] {
        let fills = zones.spots.drawings.map { (spotPrefix + ($0.objectID?.uuidString ?? "floor"), Piece.fill($0)) }
        let outlines = zones.spots.outlineDrawings.enumerated().map { (outlineName(index: $0.offset, objectID: $0.element.objectID), Piece.outline($0.element)) }
        return fills + outlines
    }

    private static func entity(for piece: Piece, named name: String, reduceTransparency: Bool) -> Entity? {
        switch piece {
        case .fill(let drawing):
            guard let mesh = mesh(for: drawing) else { return nil }
            let soft = reduceTransparency ? clearerOpacity : softOpacity
            let strong = reduceTransparency ? clearerOpacity : strongOpacity
            let entity = ModelEntity(mesh: mesh, materials: [material(opacity: soft), material(opacity: strong)])
            entity.name = name
            // Task 119 (audit M2): one fixed order for everything on a table.
            CO2GuideRenderer.sortOnTheTable(entity, .greenFill)
            return entity
        case .outline(let outline):
            guard let dashes = dashTexture, let mesh = mesh(for: outline) else { return nil }
            let opacity = outline.isBest ? outlineBestOpacity : outlineOtherOpacity
            let entity = ModelEntity(mesh: mesh, materials: [outlineMaterial(opacity: reduceTransparency ? 1 : opacity, dashes: dashes)])
            entity.name = name
            CO2GuideRenderer.sortOnTheTable(entity, .greenEdge)
            return entity
        }
    }

    /// Task b96: the outline of the `index`th patch of `MonitorPlacementSpots.outlineDrawings` (the marked spot's
    /// ring comes last). Two patches can share a top, so the index keeps the names apart.
    static func outlineName(index: Int, objectID: UUID?) -> String {
        outlinePrefix + "\(index)-" + (objectID?.uuidString ?? "floor")
    }

    /// Task b96: moves the dashes of every outline under `root` to where they are `seconds` after they were drawn.
    /// Only the material's texture offset changes; the meshes stay as they are.
    static func moveOutlines(in root: Entity, seconds: Double) {
        let offset = SIMD2<Float>(MonitorSpotOutline.textureOffset(atSeconds: seconds), 0)
        for child in root.children where child.name.hasPrefix(outlinePrefix) {
            guard let entity = child as? ModelEntity, var model = entity.model else { continue }
            var changed = false
            model.materials = model.materials.map { material in
                guard var unlit = material as? UnlitMaterial, unlit.textureCoordinateTransform.offset != offset else { return material }
                unlit.textureCoordinateTransform.offset = offset
                changed = true
                return unlit
            }
            if changed { entity.model = model }
        }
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

    /// Task b96: the ribbon, with its u along the edge in dash periods and v across it.
    private static func mesh(for outline: MonitorSpotOutlineDrawing) -> MeshResource? {
        guard !outline.triangles.isEmpty, outline.triangles.count % 3 == 0,
              outline.positions.count == outline.textureCoordinates.count,
              outline.positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        var descriptor = MeshDescriptor(name: "sensorSpotOutline")
        descriptor.positions = MeshBuffers.Positions(outline.positions)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: outline.positions.count))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(outline.textureCoordinates)
        descriptor.primitives = .triangles(outline.triangles)
        return try? MeshResource.generate(from: [descriptor])
    }

    private static func material(opacity: Float) -> UnlitMaterial {
        var material = RenderStyle.unlit(RenderStyle.sensorSpot, opacity: opacity)
        // Review S1 of task 119: in the table's fixed draw order, so it needs no depth of its own, and the ring, the glow
        // and the shadow are never notched where they cross it (the package's rule).
        material.writesDepth = MonitorPlacementSpots.greenWritesDepth
        return material
    }

    /// Task b96: the dark green, tinting the dash picture; its clear gaps stay clear (as the object icons' symbols
    /// do), and the picture repeats along the ribbon.
    private static func outlineMaterial(opacity: Float, dashes: TextureResource) -> UnlitMaterial {
        var material = UnlitMaterial()
        // Task 119 (audit S5): with mipmaps and a little anisotropy, so the dashes stay calm across a room.
        material.color = .init(tint: RenderStyle.sensorSpotOutline, texture: .init(dashes, sampler: CO2GuideRenderer.smoothSampler(repeating: true)))
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        // Review S1 of task 119: the dashes and their clear gaps don't notch what lies over them.
        material.writesDepth = MonitorPlacementSpots.greenWritesDepth
        return material
    }

    /// Task b96: one dash period, white for the dash and clear for the gap. Made once. Task 119 (audit S5): 16 pixels to
    /// a centimetre (was 4), with mipmaps.
    private static let dashTexture: TextureResource? = {
        let pixelsPerMeter: Float = 1600
        let dash = Int((MonitorSpotOutline.dashMeters * pixelsPerMeter).rounded())
        let width = Int((MonitorSpotOutline.periodMeters * pixelsPerMeter).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: 16), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: dash, height: 16))
        }
        return CO2GuideRenderer.texture(image)
    }()
}
