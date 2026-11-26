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
    private static let softOpacity: Float = 0.2
    private static let strongOpacity: Float = 0.34
    /// Task b96: the line is darker and much more opaque than the fill, so the edge reads from across a room.
    private static let outlineBestOpacity: Float = 0.9
    private static let outlineOtherOpacity: Float = 0.65

    static func root(for zones: MonitorPlacementZones) -> Entity {
        let root = Entity()
        root.name = rootName
        for (name, piece) in pieces(of: zones) {
            if let entity = entity(for: piece, named: name) { root.addChild(entity) }
        }
        return root
    }

    /// Review m3 of task 108: the green moves onto each live top as the iPad measures it. Only the entities whose
    /// drawing changed are made again; the others, and the dashes' run, stay as they are. Returns how many were made.
    @discardableResult
    static func update(_ root: Entity, from old: MonitorPlacementZones, to new: MonitorPlacementZones) -> Int {
        let before = Dictionary(pieces(of: old), uniquingKeysWith: { first, _ in first })
        let after = pieces(of: new)
        let afterByName = Dictionary(after, uniquingKeysWith: { first, _ in first })
        for child in Array(root.children) where afterByName[child.name] == nil || afterByName[child.name] != before[child.name] {
            child.removeFromParent()
        }
        var made = 0
        for (name, piece) in after where before[name] != piece || root.children.first(where: { $0.name == name }) == nil {
            guard let entity = entity(for: piece, named: name) else { continue }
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

    private static func entity(for piece: Piece, named name: String) -> Entity? {
        switch piece {
        case .fill(let drawing):
            guard let mesh = mesh(for: drawing) else { return nil }
            let entity = ModelEntity(mesh: mesh, materials: [material(opacity: softOpacity), material(opacity: strongOpacity)])
            entity.name = name
            return entity
        case .outline(let outline):
            guard let dashes = dashTexture, let mesh = mesh(for: outline) else { return nil }
            let opacity = outline.isBest ? outlineBestOpacity : outlineOtherOpacity
            let entity = ModelEntity(mesh: mesh, materials: [outlineMaterial(opacity: opacity, dashes: dashes)])
            entity.name = name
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
        RenderStyle.unlit(RenderStyle.sensorSpot, opacity: opacity)
    }

    /// Task b96: the dark green, tinting the dash picture; its clear gaps stay clear (as the object icons' symbols
    /// do), and the picture repeats along the ribbon.
    private static func outlineMaterial(opacity: Float, dashes: TextureResource) -> UnlitMaterial {
        var material = UnlitMaterial()
        var sampler = MaterialParameters.Texture.Sampler()
        sampler.modify { descriptor in
            descriptor.sAddressMode = .repeat
            descriptor.tAddressMode = .clampToEdge
            descriptor.minFilter = .linear
            descriptor.magFilter = .linear
        }
        material.color = .init(tint: RenderStyle.sensorSpotOutline, texture: .init(dashes, sampler: sampler))
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }

    /// Task b96: one dash period, white for the dash and clear for the gap, 4 pixels to a centimetre. Made once.
    private static let dashTexture: TextureResource? = {
        let pixelsPerMeter: Float = 400
        let dash = Int((MonitorSpotOutline.dashMeters * pixelsPerMeter).rounded())
        let width = Int((MonitorSpotOutline.periodMeters * pixelsPerMeter).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: 4), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: dash, height: 4))
        }
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }()
}
