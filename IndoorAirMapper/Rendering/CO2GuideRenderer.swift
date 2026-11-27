import IndoorAirMapperCore
import RealityKit
import UIKit
import simd

/// Task 104, the guide's first version (co2-placement-ar-design.md), beside `SensorZoneRenderer`: what the camera
/// draws to lead the person to the CO2 sensor's spot. All of it hangs under the AR view's marker anchor, so it hides
/// while the iPad's place isn't confirmed (rule 11) and carries the true floor shift, as the green does.
///
/// - The chevron strip on the floor: one mesh from `GuideRibbon`, an unlit chevron picture repeating along it, its
///   texture offset moved every frame (still with Reduce Motion). Faint up close. Task 116: from just ahead of the feet
///   on to the way's end (`CO2GuideModel.stripStartMeters`), and a faint copy of it that real things don't hide
///   (`hiddenStripOpacity`), so a rug, a chair or the live mesh never cuts it off and its way on behind a wall or
///   through a door still shows.
/// - The pin over the spot, seen from anywhere in the room: a thin line 45 cm up and a green dot, its slow glow still
///   with Reduce Motion. Far only.
/// - The ring lying on the top round the spot up close, closing as the person comes nearer (`GuideRing`), only while no
///   sensor stands at the spot (task 116).
/// - The sensor at its true size: since task 116 a mostly solid body tinted green on the green and grey off it, with a
///   dark screen face toward the person (`SensorGhost.bodyOpacity`, `screenBrightness`), solid white once placed, with
///   a soft contact shadow under it.
@MainActor
final class CO2GuideRenderer {
    static let rootName = "co2Guide"
    static let chevronsName = "co2Guide-chevrons"
    static let pinName = "co2Guide-pin"
    static let ringName = "co2Guide-ring"
    static let ghostName = "co2Guide-ghost"
    static let hiddenChevronsName = "co2Guide-chevrons-hidden"
    /// Task 116: the faint copy of the strip that real things don't hide (low: tune by eye).
    static let hiddenStripOpacity: Float = 0.3

    private var root: Entity?
    private var chevrons: ModelEntity?
    private var hiddenChevrons: ModelEntity?
    private var pin: Entity?
    private var pinDot: ModelEntity?
    private var ring: ModelEntity?
    private var ghost: Entity?
    private var ghostBox: ModelEntity?
    private var ghostScreen: ModelEntity?
    private var ghostLook: CO2GuideModel.Ghost.Look?
    /// Review m2: the Reduce Transparency boost the ghost, the ring and the pin were made with.
    private var madeWithExtra: Float?
    /// Review m1: the strip's entity and material are kept for the visit; only its mesh is replaced as the person walks.
    private var stripShown = false
    private var hiddenStripShown = false
    private var drawnRevision = -1
    private var drawnStart: Float = -1
    private var drawnOwnSpaceEnd: Float = -1
    private var lastStripAt: TimeInterval = -.infinity
    private var startedAt: TimeInterval?

    /// Every frame while the sensor is placed and the guide exists.
    func sync(_ guide: CO2GuideModel, under parent: Entity, now: TimeInterval, reduceMotion: Bool, reduceTransparency: Bool) {
        let root = ensureRoot(under: parent)
        if startedAt == nil { startedAt = now }
        guard let target = guide.target else {
            root.isEnabled = false
            return
        }
        root.isEnabled = true
        let extra = reduceTransparency ? CO2GuideConstants.reduceTransparencyBoost : 0
        if madeWithExtra != extra {
            // Review m2: Reduce Transparency reaches the first ghost, the ring and the pin too, also when it changes.
            madeWithExtra = extra
            pin?.removeFromParent()
            pin = nil
            pinDot = nil
            ring?.removeFromParent()
            ring = nil
            ghostLook = nil
            // Task 116: the sensor's screen is solid either way; its body is made again with the new opacity.
        }
        let stage = guide.stage
        let isClose = stage != .far
        // Review S8: the ring and the pin stand on the real top, as the ghost does.
        let spot = guide.spotOnTheTop ?? target.position

        // The strip, rebuilt when the way changes or the person has walked on along it. Task 116: from just ahead of
        // the feet, always on to the way's end.
        let start = guide.stripStartMeters
        let ownSpaceEnd = guide.ownSpaceEndMeters
        if guide.wayRevision != drawnRevision
            || ((abs(start - drawnStart) >= 0.15 || abs(ownSpaceEnd - drawnOwnSpaceEnd) >= 0.15) && now - lastStripAt >= 0.25) {
            drawnRevision = guide.wayRevision
            drawnStart = start
            drawnOwnSpaceEnd = ownSpaceEnd
            lastStripAt = now
            rebuildStrip(guide.way, from: start, ownSpaceEnd: ownSpaceEnd, floorY: guide.stripFloorY, under: root)
        }
        let offset = reduceMotion ? 0 : GuideRibbon.textureOffset(atSeconds: now - (startedAt ?? now))
        if let chevrons {
            chevrons.isEnabled = stripShown && !guide.isPlaced
            chevrons.components.set(OpacityComponent(opacity: min(1, (isClose ? 0.25 : 0.9) + extra)))
            moveChevrons(chevrons, offset: offset)
        }
        if let hiddenChevrons {
            hiddenChevrons.isEnabled = hiddenStripShown && !guide.isPlaced && !isClose
            hiddenChevrons.components.set(OpacityComponent(opacity: min(1, Self.hiddenStripOpacity + extra / 2)))
            moveChevrons(hiddenChevrons, offset: offset)
        }

        // The pin, far away only.
        let pin = ensurePin(under: root, extra: extra)
        pin.isEnabled = !isClose && !guide.isPlaced
        pin.position = spot
        if let pinDot {
            let glow: Float = reduceMotion ? 1 : 0.7 + 0.3 * (0.5 + 0.5 * Float(sin(2 * Double.pi * (now - (startedAt ?? now)) / 2)))
            pinDot.components.set(OpacityComponent(opacity: glow))
        }

        // The ring up close, closing as the person comes nearer.
        let ring = ensureRing(under: root, extra: extra)
        // Task 116: never a circle round the sensor. Review m1: it marks the spot while the sensor stands elsewhere.
        let ghostAway = guide.ghost.map { simd_distance(SIMD2($0.position.x, $0.position.z), SIMD2(spot.x, spot.z)) }
        let diameter = GuideRing.diameter(distanceMeters: guide.distanceMeters ?? CO2GuideConstants.ringFarMeters)
        // Second review m1: the ring's line keeps clear of the sensor.
        ring.isEnabled = GuideRing.isShown(stage: stage, ghostDistanceFromSpotMeters: ghostAway, ringDiameterMeters: diameter, isPlaced: guide.isPlaced)
        ring.position = spot + SIMD3(0, MonitorPlacementSpots.drawingLiftMeters + 0.002, 0)
        ring.scale = SIMD3(diameter, 1, diameter)

        // The see-through sensor.
        if let state = guide.ghost {
            let ghost = ensureGhost(under: root)
            ghost.isEnabled = true
            ghost.position = state.position + SIMD3(0, 0.002, 0)
            ghost.orientation = simd_quatf(angle: atan2(state.facing.x, state.facing.z), axis: SIMD3(0, 1, 0))
            if state.look != ghostLook {
                ghostLook = state.look
                ghostBox?.model?.materials = Self.ghostBodyMaterials(state.look, reduceTransparency: reduceTransparency)
                ghostScreen?.isEnabled = state.look != .placed
            }
        } else {
            ghost?.isEnabled = false
        }
    }

    /// Everything drawn goes: the camera view lives on after the screen (AR-SESSION-RULES rule 3a).
    func remove() {
        root?.removeFromParent()
        root = nil
        chevrons = nil
        hiddenChevrons = nil
        pin = nil
        pinDot = nil
        ring = nil
        ghost = nil
        ghostBox = nil
        ghostScreen = nil
        ghostLook = nil
        madeWithExtra = nil
        stripShown = false
        hiddenStripShown = false
        drawnRevision = -1
        drawnStart = -1
        drawnOwnSpaceEnd = -1
        startedAt = nil
    }

    // MARK: - Pieces

    private func ensureRoot(under parent: Entity) -> Entity {
        if let root, root.parent === parent { return root }
        root?.removeFromParent()
        let made = Entity()
        made.name = Self.rootName
        parent.addChild(made)
        root = made
        chevrons = nil
        hiddenChevrons = nil
        stripShown = false
        pin = nil
        pinDot = nil
        ring = nil
        ghost = nil
        ghostBox = nil
        ghostScreen = nil
        ghostLook = nil
        drawnRevision = -1
        return made
    }

    /// Review M1: on the real floor (`GuideFloor`), not the room model's. Review m1: the one entity and its material are
    /// kept; walking only replaces the mesh.
    private func rebuildStrip(_ way: SensorSpotWay?, from start: Float, ownSpaceEnd: Float, floorY: Float?, under root: Entity) {
        guard let way, let drawing = GuideRibbon.drawing(along: way.points, fromMeters: start, floorY: floorY),
              let mesh = Self.mesh(for: drawing) else {
            stripShown = false
            hiddenStripShown = false
            chevrons?.isEnabled = false
            hiddenChevrons?.isEnabled = false
            return
        }
        stripShown = true
        // Review S7: the faint copy only in the person's own space, never through a wall or past a doorway.
        let hiddenMesh = GuideRibbon.drawing(along: way.points, fromMeters: start, toMeters: ownSpaceEnd, floorY: floorY).flatMap(Self.mesh(for:))
        hiddenStripShown = hiddenMesh != nil
        if let chevrons, chevrons.parent === root, let hiddenChevrons, hiddenChevrons.parent === root {
            chevrons.model?.mesh = mesh
            if let hiddenMesh { hiddenChevrons.model?.mesh = hiddenMesh }
            return
        }
        chevrons?.removeFromParent()
        hiddenChevrons?.removeFromParent()
        guard let texture = Self.chevronTexture else { return }
        let entity = ModelEntity(mesh: mesh, materials: [Self.chevronMaterial(texture)])
        entity.name = Self.chevronsName
        root.addChild(entity)
        chevrons = entity
        // Task 116: the faint copy real things don't hide.
        let hidden = ModelEntity(mesh: hiddenMesh ?? mesh, materials: [Self.chevronMaterial(texture, overRealThings: true)])
        hidden.name = Self.hiddenChevronsName
        root.addChild(hidden)
        hiddenChevrons = hidden
    }

    private func moveChevrons(_ entity: ModelEntity, offset: Float) {
        guard var model = entity.model else { return }
        let shift = SIMD2<Float>(offset, 0)
        var changed = false
        model.materials = model.materials.map { material in
            guard var unlit = material as? UnlitMaterial, unlit.textureCoordinateTransform.offset != shift else { return material }
            unlit.textureCoordinateTransform.offset = shift
            changed = true
            return unlit
        }
        if changed { entity.model = model }
    }

    private func ensurePin(under root: Entity, extra: Float) -> Entity {
        if let pin { return pin }
        let made = Entity()
        made.name = Self.pinName
        let height = CO2GuideConstants.pinHeightMeters
        // The line fades toward its top: two pieces, the upper one fainter.
        let lower = ModelEntity(mesh: .generateCylinder(height: height * 0.6, radius: CO2GuideConstants.pinLineMeters / 2),
                                materials: [RenderStyle.unlit(RenderStyle.sensorSpotOutline, opacity: min(1, 0.85 + extra))])
        lower.position = SIMD3(0, height * 0.3, 0)
        let upper = ModelEntity(mesh: .generateCylinder(height: height * 0.4, radius: CO2GuideConstants.pinLineMeters / 2),
                                materials: [RenderStyle.unlit(RenderStyle.sensorSpotOutline, opacity: min(1, 0.4 + extra))])
        upper.position = SIMD3(0, height * 0.8, 0)
        let dot = ModelEntity(mesh: .generateSphere(radius: CO2GuideConstants.pinDotMeters / 2),
                              materials: [RenderStyle.unlit(RenderStyle.sensorSpot, opacity: 0.95)])
        dot.position = SIMD3(0, height, 0)
        dot.components.set(BillboardComponent())
        made.addChild(lower)
        made.addChild(upper)
        made.addChild(dot)
        root.addChild(made)
        pin = made
        pinDot = dot
        return made
    }

    private func ensureRing(under root: Entity, extra: Float) -> ModelEntity {
        if let ring { return ring }
        var material = UnlitMaterial()
        if let texture = Self.ringTexture {
            material.color = .init(tint: RenderStyle.sensorSpotOutline, texture: .init(texture))
        } else {
            material.color = .init(tint: RenderStyle.sensorSpotOutline)
        }
        material.blending = .transparent(opacity: .init(floatLiteral: min(1, 0.9 + extra)))
        let made = ModelEntity(mesh: .generatePlane(width: 1, depth: 1), materials: [material])
        made.name = Self.ringName
        root.addChild(made)
        ring = made
        return made
    }

    private func ensureGhost(under root: Entity) -> Entity {
        if let ghost { return ghost }
        let parts = Self.makeSensor()
        root.addChild(parts.sensor)
        ghost = parts.sensor
        ghostBox = parts.body
        ghostScreen = parts.screen
        // Review m2: nil, so the first look sets its material with the Reduce Transparency setting.
        ghostLook = nil
        return parts.sensor
    }

    /// Task 116: the sensor as the camera draws it, also used by the guide's test screen: the Aranet4 at its true
    /// size, standing upright on the surface, its screen (local +z) turned to the person. A body, a dark screen on its
    /// front with a rim of the body round it, and a soft shadow under it.
    static func makeSensor(look: CO2GuideModel.Ghost.Look = .green, reduceTransparency: Bool = false) -> (sensor: Entity, body: ModelEntity, screen: ModelEntity) {
        let made = Entity()
        made.name = Self.ghostName
        let width = CO2GuideConstants.sensorWidthMeters
        let thickness = CO2GuideConstants.sensorThicknessMeters
        let box = ModelEntity(mesh: .generateBox(width: width, height: width, depth: thickness, cornerRadius: 0.006, splitFaces: true),
                              materials: Self.ghostBodyMaterials(look, reduceTransparency: reduceTransparency))
        box.position = SIMD3(0, width / 2, 0)
        let inset = SensorGhost.screenInsetMeters
        let screenWidth = width - 2 * inset
        let screenHeight = width * 0.55
        let screenMaterial = RenderStyle.unlit(UIColor(white: CGFloat(SensorGhost.screenBrightness), alpha: 1), opacity: SensorGhost.screenOpacity)
        let screen = ModelEntity(mesh: .generateBox(width: screenWidth, height: screenHeight, depth: 0.001, cornerRadius: 0.002),
                                 materials: [screenMaterial])
        // On the front face, in its upper part, as the real one's screen sits above its button.
        screen.position = SIMD3(0, width - inset - screenHeight / 2, thickness / 2 + 0.0006)
        screen.isEnabled = look != .placed
        var shadowMaterial = UnlitMaterial()
        if let texture = Self.shadowTexture {
            shadowMaterial.color = .init(tint: .black, texture: .init(texture))
        } else {
            shadowMaterial.color = .init(tint: .black)
        }
        shadowMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.45))
        let shadow = ModelEntity(mesh: .generatePlane(width: width * 1.6, depth: width * 1.6), materials: [shadowMaterial])
        shadow.position = SIMD3(0, 0.001, 0)
        made.addChild(shadow)
        made.addChild(box)
        made.addChild(screen)
        return (made, box, screen)
    }

    /// Task 116: mostly solid, so it reads as the real sensor, not a see-through box; tinted to say good spot or not.
    /// One shade per face (the box's faces in RealityKit's order: front, top, back, bottom, right, left), lit from
    /// above, so its shape reads without the room's light.
    static func ghostBodyMaterials(_ look: CO2GuideModel.Ghost.Look, reduceTransparency: Bool) -> [UnlitMaterial] {
        let opacity: Float = look == .placed ? 1 : SensorGhost.bodyOpacity(reduceTransparency: reduceTransparency)
        let base: (red: CGFloat, green: CGFloat, blue: CGFloat)
        switch look {
        case .green: base = (0.46, 0.80, 0.54)
        case .grey: base = (0.74, 0.74, 0.74)
        case .placed: base = (0.94, 0.94, 0.94)
        }
        return [1.0, 1.15, 0.8, 0.6, 0.78, 0.9].map { (shade: CGFloat) in
            RenderStyle.unlit(UIColor(red: min(base.red * shade, 1), green: min(base.green * shade, 1), blue: min(base.blue * shade, 1), alpha: 1),
                              opacity: opacity)
        }
    }

    static func mesh(for drawing: GuideRibbonDrawing) -> MeshResource? {
        guard !drawing.triangles.isEmpty, drawing.positions.count == drawing.textureCoordinates.count,
              drawing.positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        var descriptor = MeshDescriptor(name: chevronsName)
        descriptor.positions = MeshBuffers.Positions(drawing.positions)
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: drawing.positions.count))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(drawing.textureCoordinates)
        descriptor.primitives = .triangles(drawing.triangles)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// Task 116: `overRealThings` draws it over what the camera sees in front of it (no depth test), for the faint copy.
    static func chevronMaterial(_ texture: TextureResource, overRealThings: Bool = false) -> UnlitMaterial {
        var material = UnlitMaterial()
        var sampler = MaterialParameters.Texture.Sampler()
        sampler.modify { descriptor in
            descriptor.sAddressMode = .repeat
            descriptor.tAddressMode = .clampToEdge
            descriptor.minFilter = .linear
            descriptor.magFilter = .linear
        }
        material.color = .init(tint: .white, texture: .init(texture, sampler: sampler))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        if overRealThings {
            material.readsDepth = false
            material.writesDepth = false
        }
        return material
    }

    // MARK: - Pictures, made once

    /// One chevron period: a dark green ">" with a thin white rim over the first half, clear after it, pointing
    /// along +u (toward the spot).
    static let chevronTexture: TextureResource? = {
        let width = 120, height = 48
        let half = CGFloat(width) * CGFloat(GuideRibbon.chevronMeters / GuideRibbon.periodMeters)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 6, y: 5))
            path.addLine(to: CGPoint(x: half * 0.5, y: 5))
            path.addLine(to: CGPoint(x: half - 4, y: CGFloat(height) / 2))
            path.addLine(to: CGPoint(x: half * 0.5, y: CGFloat(height) - 5))
            path.addLine(to: CGPoint(x: 6, y: CGFloat(height) - 5))
            path.addLine(to: CGPoint(x: half * 0.5 - 2, y: CGFloat(height) / 2))
            path.close()
            UIColor(red: 0.04, green: 0.40, blue: 0.16, alpha: 1).setFill()
            path.fill()
            UIColor.white.setStroke()
            path.lineWidth = 2.5
            path.lineJoinStyle = .round
            path.stroke()
        }
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }()

    /// A white ring on clear, tinted green by the material.
    private static let ringTexture: TextureResource? = {
        let side: CGFloat = 256
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let line: CGFloat = 16
            let path = UIBezierPath(ovalIn: CGRect(x: line / 2 + 2, y: line / 2 + 2, width: side - line - 4, height: side - line - 4))
            path.lineWidth = line
            UIColor.white.setStroke()
            path.stroke()
        }
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }()

    /// A soft dark round shadow, darkest in the middle.
    private static let shadowTexture: TextureResource? = {
        let side: CGFloat = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
            let middle = CGPoint(x: side / 2, y: side / 2)
            context.cgContext.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: side / 2, options: [])
        }
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }()
}
