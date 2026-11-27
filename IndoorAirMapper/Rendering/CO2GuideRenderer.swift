import IndoorAirMapperCore
import RealityKit
import UIKit
import simd

/// Task 104, the guide's first version (co2-placement-ar-design.md), beside `SensorZoneRenderer`: what the camera
/// draws to lead the person to the CO2 sensor's spot. All of it hangs under the AR view's marker anchor, so it hides
/// while the iPad's place isn't confirmed (rule 11) and carries the true floor shift, as the green does.
///
/// - The chevrons on the floor. Task 119 (the owner, build 100: the arrows looked "animated within a box", sliced at
///   its edges): each chevron is its own small whole picture placed along the rounded way (`GuideChevronTrail`),
///   moving toward the spot (still with Reduce Motion), fading in and out as a whole near the strip's ends, never
///   sliced. The strip runs from near the feet on to just before the table's edge at the same strength in every phase
///   (`GuideStrip`), its start glides with the person, a new route fades in while the old one fades out, and its floor
///   height glides to a new reading. A faint copy that real things don't hide (task 116) follows the same rule at its
///   own end. A small soft mark lies where the route ends, where to stand (`GuideStandMark`).
/// - The pin over the spot, seen from anywhere in the room: a line 45 cm up and a green dot, its slow glow still with
///   Reduce Motion. Far only, faded in and out (task 119).
/// - The ring lying on the top round the spot up close while no sensor stands there (task 116), faded in and out.
/// - The sensor at its true size. Task 119 (the owner: "more like the white box from before"): a white box with a light
///   grey screen face toward the person, standing on the drawn green (not inside it), a soft green or grey glow at its
///   base saying good spot or not, breathing gently (steady with Reduce Motion, solid with Reduce Transparency); solid
///   white with no glow once placed. It glides and turns smoothly (`SensorGhostMotion`).
/// Everything on a table is drawn in one fixed order (`tableSortGroup`): the green, its edge, the ring, the shadow, the
/// glow, the sensor, so what shows never depends on distance sorting.
@MainActor
final class CO2GuideRenderer {
    static let rootName = "co2Guide"
    static let chevronsName = "co2Guide-chevrons"
    static let pinName = "co2Guide-pin"
    static let ringName = "co2Guide-ring"
    static let ghostName = "co2Guide-ghost"
    static let hiddenChevronsName = "co2Guide-chevrons-hidden"
    static let standMarkName = "co2Guide-standHere"
    /// Review S2 of task 119: the chevrons of the last step, past where to stand, drawn over real things.
    static let stepChevronsName = "co2Guide-chevrons-step"
    /// Task 116: the faint copy of the strip that real things don't hide (task 119: the package's number).
    static let hiddenStripOpacity: Float = GuideStrip.faintOpacity

    /// Task 119 (audit M2): one fixed draw order for everything on a table.
    static let tableSortGroup = ModelSortGroup(depthPass: nil)
    enum TableOrder: Int32 { case greenFill = 0, greenEdge, ring, shadow, glow, sensorBody, sensorScreen }

    static func sortOnTheTable(_ entity: Entity, _ order: TableOrder) {
        entity.components.set(ModelSortGroupComponent(group: tableSortGroup, order: order.rawValue))
    }

    /// Review m4 of task 119: one fixed order on the floor too: the stand-here mark, the chevrons, the last step's
    /// chevrons, the faint copy.
    static let floorSortGroup = ModelSortGroup(depthPass: nil)
    enum FloorOrder: Int32 { case standMark = 0, chevrons, stepChevrons, faint }

    private var root: Entity?
    /// The chevrons of the current route and their faint copy, each a container of whole chevrons.
    private var chevrons: Entity?
    private var hiddenChevrons: Entity?
    private var stepChevrons: Entity?
    /// Task 119 (audit S4): the containers of an old route, fading out.
    private var leaving: [(entities: [Entity], opacity: Float)] = []
    /// Review m2 of task 119: the faint copy's end glides as the start does.
    private var shownFaintEnd: Float?
    /// Second review S4 of task 119: the strength last shown, so a hiding strip fades from it.
    private var lastShownStrength: (opacity: Float, faint: Float)?
    private var trail: GuideChevronTrail?
    private var drawnRevision = -1
    private var stripFade: Float = 0
    private var shownStart: Float?
    private var floorY: Float?
    private var standMark: ModelEntity?
    private var standFade: Float = 0
    private var pin: Entity?
    private var pinDot: ModelEntity?
    private var pinFade: Float = 0
    private var ring: ModelEntity?
    private var ringFade: Float = 0
    private var ghost: Entity?
    private var ghostBox: ModelEntity?
    private var ghostScreen: ModelEntity?
    private var ghostGlow: ModelEntity?
    private var ghostLook: CO2GuideModel.Ghost.Look?
    private var ghostFade: Float = 0
    private var ghostMotion = SensorGhostMotion()
    /// Review m2: the Reduce Transparency boost the ghost, the ring and the pin were made with.
    private var madeWithExtra: Float?
    private var lastFrameAt: TimeInterval?
    private var startedAt: TimeInterval?
    /// Task 119: the recorder's lines for what the strip draws, only when it changes.
    private var stripLog = GuideStripLog()

    /// Every frame while the sensor is placed and the guide exists.
    func sync(_ guide: CO2GuideModel, under parent: Entity, now: TimeInterval, reduceMotion: Bool, reduceTransparency: Bool) {
        let root = ensureRoot(under: parent)
        if startedAt == nil { startedAt = now }
        let elapsed = min(max(now - (lastFrameAt ?? now), 0), 0.25)
        lastFrameAt = now
        guard let target = guide.target else {
            root.isEnabled = false
            logStrip(guide.strip, now: now)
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
        }
        let stage = guide.stage
        let isClose = stage != .far
        // Review S8: the ring and the pin stand on the real top, as the ghost does.
        let spot = guide.spotOnTheTop ?? target.position

        syncStrip(guide, under: root, now: now, elapsed: elapsed, reduceMotion: reduceMotion, extra: extra)

        // The pin, far away only, faded in and out (audit S3).
        let pin = ensurePin(under: root, extra: extra)
        pinFade = GuideEase.fade(pinFade, toward: !isClose && !guide.isPlaced ? 1 : 0, elapsed: elapsed, reduceMotion: reduceMotion)
        pin.isEnabled = pinFade > 0.001
        pin.components.set(OpacityComponent(opacity: pinFade))
        pin.position = spot
        if let pinDot {
            let glow: Float = reduceMotion ? 1 : 0.7 + 0.3 * (0.5 + 0.5 * Float(sin(2 * Double.pi * (now - (startedAt ?? now)) / 2)))
            pinDot.components.set(OpacityComponent(opacity: glow))
        }

        // The ring up close, closing as the person comes nearer, faded in and out.
        let ring = ensureRing(under: root, extra: extra)
        // Task 116: never a circle round the sensor. Review m1: it marks the spot while the sensor stands elsewhere.
        let ghostAway = guide.ghost.map { simd_distance(SIMD2($0.position.x, $0.position.z), SIMD2(spot.x, spot.z)) }
        let diameter = GuideRing.diameter(distanceMeters: guide.distanceMeters ?? CO2GuideConstants.ringFarMeters)
        // Second review m1: the ring's line keeps clear of the sensor.
        let ringShown = GuideRing.isShown(stage: stage, ghostDistanceFromSpotMeters: ghostAway, ringDiameterMeters: diameter, isPlaced: guide.isPlaced)
        ringFade = GuideEase.fade(ringFade, toward: ringShown ? 1 : 0, elapsed: elapsed, reduceMotion: reduceMotion)
        ring.isEnabled = ringFade > 0.001
        ring.components.set(OpacityComponent(opacity: ringFade))
        ring.position = spot + SIMD3(0, MonitorPlacementSpots.drawingLiftMeters + 0.002, 0)
        ring.scale = SIMD3(diameter, 1, diameter)

        syncGhost(guide, under: root, now: now, elapsed: elapsed, reduceMotion: reduceMotion, reduceTransparency: reduceTransparency)
    }

    /// Task 119: the camera screen's anchor is hidden (the iPad's place isn't confirmed), so nothing of the guide shows.
    func noteHidden(_ guide: CO2GuideModel, now: TimeInterval) {
        var strip = guide.strip
        strip.hiddenBecause = .placeNotConfirmed
        logStrip(strip, now: now)
        lastFrameAt = nil
    }

    /// Everything drawn goes: the camera view lives on after the screen (AR-SESSION-RULES rule 3a).
    func remove() {
        root?.removeFromParent()
        root = nil
        resetPieces()
        startedAt = nil
        lastFrameAt = nil
    }

    private func resetPieces() {
        chevrons = nil
        hiddenChevrons = nil
        stepChevrons = nil
        shownFaintEnd = nil
        lastShownStrength = nil
        leaving = []
        trail = nil
        drawnRevision = -1
        stripFade = 0
        shownStart = nil
        floorY = nil
        standMark = nil
        standFade = 0
        pin = nil
        pinDot = nil
        pinFade = 0
        ring = nil
        ringFade = 0
        ghost = nil
        ghostBox = nil
        ghostScreen = nil
        ghostGlow = nil
        ghostLook = nil
        ghostFade = 0
        ghostMotion = SensorGhostMotion()
        madeWithExtra = nil
    }

    private func logStrip(_ strip: GuideStrip, now: TimeInterval) {
        if let line = stripLog.line(for: strip, now: now) { AppLog.record("sensor", line) }
    }

    // MARK: - The strip

    private func syncStrip(_ guide: CO2GuideModel, under root: Entity, now: TimeInterval, elapsed: TimeInterval, reduceMotion: Bool, extra: Float) {
        let strip = guide.strip
        // A new route: the old chevrons stay where they are and fade out while the new ones fade in (audit S4).
        if guide.wayRevision != drawnRevision {
            drawnRevision = guide.wayRevision
            let old = [chevrons, stepChevrons, hiddenChevrons].compactMap { $0 }
            if stripFade > 0.01, !old.isEmpty {
                for entity in old { entity.name += "-leaving" }
                leaving.append((old, stripFade))
            } else {
                for entity in old { entity.removeFromParent() }
            }
            chevrons = nil
            stepChevrons = nil
            hiddenChevrons = nil
            stripFade = 0
            shownStart = nil
            shownFaintEnd = nil
            trail = guide.stripPoints.map { GuideChevronTrail(points: $0, floorY: 0) }
        }
        // Audit S2: the floor glides to a new reading instead of the strip being made again.
        if let target = guide.stripFloorY {
            floorY = floorY.map { GuideEase.toward($0, target, elapsed: elapsed, seconds: GuideEase.heightSeconds) } ?? target
        }
        let y = floorY ?? 0
        let chevrons = ensureContainer(&self.chevrons, named: Self.chevronsName, under: root)
        let stepChevrons = ensureContainer(&self.stepChevrons, named: Self.stepChevronsName, under: root)
        let hiddenChevrons = ensureContainer(&self.hiddenChevrons, named: Self.hiddenChevronsName, under: root)
        for container in [chevrons, stepChevrons, hiddenChevrons] { container.position.y = y }
        for index in leaving.indices.reversed() {
            leaving[index].opacity = GuideEase.fade(leaving[index].opacity, toward: 0, elapsed: elapsed, reduceMotion: reduceMotion)
            guard leaving[index].opacity > 0.001 else {
                for entity in leaving[index].entities { entity.removeFromParent() }
                leaving.remove(at: index)
                continue
            }
            for entity in leaving[index].entities { entity.components.set(OpacityComponent(opacity: leaving[index].opacity)) }
        }
        let shown = strip.hiddenBecause == nil && trail != nil && !guide.isPlaced
        stripFade = GuideEase.fade(stripFade, toward: shown ? 1 : 0, elapsed: elapsed, reduceMotion: reduceMotion)
        guard let trail, stripFade > 0.001 else {
            for container in [chevrons, stepChevrons, hiddenChevrons] { container.isEnabled = false }
            syncStandMark(guide, strip: strip, shown: false, under: root, elapsed: elapsed, reduceMotion: reduceMotion, extra: extra)
            logStrip(strip, now: now)
            return
        }
        for container in [chevrons, stepChevrons, hiddenChevrons] { container.isEnabled = true }
        // Audit M1: the start glides with the person, so a chevron at it fades rather than pops (review m1: both ways).
        if shown {
            shownStart = GuideChevronTrail.followedStart(shown: shownStart, target: strip.startMeters, elapsed: elapsed)
            // Review m2: the faint copy's end glides too; second review S2: forward only, back at once.
            shownFaintEnd = GuideChevronTrail.followedFaintEnd(shown: shownFaintEnd, target: strip.faintEndMeters, elapsed: elapsed)
            lastShownStrength = (strip.opacity, strip.faintOpacity)
        }
        let start = shownStart ?? strip.startMeters
        let faintEnd = shownFaintEnd ?? strip.faintEndMeters
        // Review m3: at most `maximumChevrons` from the start, the cut inside the trail's own fade.
        let end = min(strip.endMeters, start + Float(Self.maximumChevrons) * GuideRibbon.periodMeters)
        let seconds: Double? = reduceMotion ? nil : now - (startedAt ?? now)
        let all = trail.chevrons(fromMeters: start, toMeters: end, atSeconds: seconds)
        // Review S2: the last step past where to stand (checked clear of furniture and walls) is drawn over real
        // things at full strength, so the table's live mesh or a threshold never cuts the last chevrons in two; it has
        // no faint copy. Second review M1: only while the person can see it (in their own space, within 2 m of where
        // to stand); otherwise real things hide it like the rest.
        let stepOverRealThings = GuideStrip.drawsTheStepOverRealThings(strip, personToStandMeters: guide.personToStandMeters)
        let stepFrom = stepOverRealThings ? guide.standHereMeters ?? .infinity : .infinity
        let main = all.filter { $0.fromMeters < stepFrom }
        let step = all.filter { $0.fromMeters >= stepFrom }
        let faint = trail.chevrons(fromMeters: start, toMeters: min(faintEnd, end), atSeconds: seconds).filter { $0.fromMeters < stepFrom }
        // Second review S4: while it fades out after hiding, from the strength last shown.
        let strength = GuideStrip.drawnStrength(strip, lastShown: lastShownStrength)
        let fullOpacity = min(1, strength.opacity + extra)
        let fullFaint = min(1, strength.faint + extra / 2)
        let mainOpacity = fullOpacity * stripFade
        let faintOpacity = fullFaint * stripFade
        Self.place(main, in: chevrons, opacity: mainOpacity, overRealThings: false, order: .chevrons)
        Self.place(step, in: stepChevrons, opacity: mainOpacity, overRealThings: true, order: .stepChevrons)
        Self.place(faint, in: hiddenChevrons, opacity: faintOpacity, overRealThings: true, order: .faint)
        syncStandMark(guide, strip: strip, shown: shown, under: root, elapsed: elapsed, reduceMotion: reduceMotion, extra: extra)
        // Review m7: the recorder says what is drawn: the glided start and faint end, the drawn strength (second review
        // S3: without the fade, so a fade in or out writes no line a frame).
        var drawn = strip
        drawn.startMeters = start
        drawn.faintEndMeters = faintEnd
        drawn.opacity = strip.hiddenBecause == nil ? fullOpacity : 0
        drawn.faintOpacity = strip.hiddenBecause == nil ? fullFaint : 0
        logStrip(drawn, now: now)
    }

    private func ensureContainer(_ slot: inout Entity?, named name: String, under root: Entity) -> Entity {
        if let entity = slot, entity.parent === root { return entity }
        slot?.removeFromParent()
        let made = Entity()
        made.name = name
        root.addChild(made)
        slot = made
        return made
    }

    /// Task 119: the whole chevrons as drawn, one small entity each, made as needed and kept for the visit; each frame
    /// only their place, turn and strength change. Used by the camera screen and the harness alike.
    static func place(_ chevrons: [GuideChevronTrail.Chevron], in container: Entity, opacity: Float, overRealThings: Bool,
                      order: FloorOrder) {
        guard let mesh = chevronMesh, let texture = chevronTexture else { return }
        var pieces = container.children.compactMap { $0 as? ModelEntity }
        while pieces.count < min(chevrons.count, maximumChevrons) {
            let made = ModelEntity(mesh: mesh, materials: [chevronMaterial(texture, overRealThings: overRealThings)])
            made.components.set(ModelSortGroupComponent(group: floorSortGroup, order: order.rawValue))
            container.addChild(made)
            pieces.append(made)
        }
        for (index, piece) in pieces.enumerated() {
            guard index < chevrons.count else {
                piece.isEnabled = false
                continue
            }
            let chevron = chevrons[index]
            piece.isEnabled = true
            piece.position = chevron.center
            piece.orientation = simd_quatf(angle: atan2(-chevron.heading.z, chevron.heading.x), axis: SIMD3(0, 1, 0))
            piece.components.set(OpacityComponent(opacity: max(0, min(1, opacity * chevron.opacity))))
        }
    }

    /// At most this many chevrons are drawn, the nearest first (a long way stays calm).
    static let maximumChevrons = 40

    /// Audit S1: a small soft mark on the floor where the route ends, where to stand, while the strip shows.
    private func syncStandMark(_ guide: CO2GuideModel, strip: GuideStrip, shown: Bool, under root: Entity,
                               elapsed: TimeInterval, reduceMotion: Bool, extra: Float) {
        let place = guide.standHere
        standFade = GuideEase.fade(standFade, toward: shown && place != nil ? 1 : 0, elapsed: elapsed, reduceMotion: reduceMotion)
        guard standFade > 0.001 || standMark != nil else { return }
        let mark: ModelEntity
        if let standMark, standMark.parent === root {
            mark = standMark
        } else {
            mark = Self.makeStandMark()
            root.addChild(mark)
            standMark = mark
        }
        mark.isEnabled = standFade > 0.001
        if let place {
            mark.position = SIMD3(place.x, (floorY ?? place.y) + GuideRibbon.liftMeters - 0.002, place.z)
        }
        mark.components.set(OpacityComponent(opacity: min(1, GuideStandMark.opacity + extra) * standFade))
    }

    /// Audit S1: the stand-here mark, a soft green disc with a brighter rim, lying flat (also for the harness).
    static func makeStandMark() -> ModelEntity {
        var material = UnlitMaterial()
        if let texture = standTexture {
            material.color = .init(tint: RenderStyle.sensorSpotOutline, texture: .init(texture, sampler: smoothSampler(repeating: false)))
        } else {
            material.color = .init(tint: RenderStyle.sensorSpotOutline)
        }
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.writesDepth = false
        let size = GuideStandMark.diameterMeters
        let mark = ModelEntity(mesh: .generatePlane(width: size, depth: size), materials: [material])
        mark.name = standMarkName
        mark.components.set(ModelSortGroupComponent(group: floorSortGroup, order: FloorOrder.standMark.rawValue))
        return mark
    }

    // MARK: - The sensor

    private func syncGhost(_ guide: CO2GuideModel, under root: Entity, now: TimeInterval, elapsed: TimeInterval,
                           reduceMotion: Bool, reduceTransparency: Bool) {
        let state = guide.ghost
        ghostFade = GuideEase.fade(ghostFade, toward: state != nil ? 1 : 0, elapsed: elapsed, reduceMotion: reduceMotion)
        guard state != nil || ghostFade > 0.001 else {
            ghost?.isEnabled = false
            ghostMotion.reset()
            return
        }
        let ghost = ensureGhost(under: root)
        ghost.isEnabled = true
        if let state {
            // Audit M2: on the drawn green it stands on the green, not inside it; one rule for the app and the harness.
            let place = SensorGhost.standingPoint(state.position, spots: guide.spots)
            ghostMotion.update(target: place, targetAngle: atan2(state.facing.x, state.facing.z), elapsed: elapsed, reduceMotion: reduceMotion)
            if state.look != ghostLook {
                ghostLook = state.look
                ghostBox?.model?.materials = Self.ghostBodyMaterials(state.look, reduceTransparency: reduceTransparency)
                ghostScreen?.isEnabled = state.look != .placed
                if let ghostGlow { Self.tintGlow(ghostGlow, look: state.look) }
            }
        }
        if let position = ghostMotion.position { ghost.position = position }
        ghost.orientation = simd_quatf(angle: ghostMotion.angle, axis: SIMD3(0, 1, 0))
        ghost.components.set(OpacityComponent(opacity: ghostFade * ghostMotion.opacity))
        if let ghostGlow {
            let breathing = SensorGhost.baseGlowOpacity(seconds: now - (startedAt ?? now), reduceMotion: reduceMotion, reduceTransparency: reduceTransparency)
            ghostGlow.isEnabled = ghostLook != .placed
            ghostGlow.components.set(OpacityComponent(opacity: breathing))
        }
    }

    // MARK: - Pieces

    private func ensureRoot(under parent: Entity) -> Entity {
        if let root, root.parent === parent { return root }
        root?.removeFromParent()
        let made = Entity()
        made.name = Self.rootName
        parent.addChild(made)
        root = made
        resetPieces()
        return made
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
        // Audit m1: a sphere looks the same from every side, so it needs no billboard.
        let dot = ModelEntity(mesh: .generateSphere(radius: CO2GuideConstants.pinDotMeters / 2),
                              materials: [RenderStyle.unlit(RenderStyle.sensorSpot, opacity: 0.95)])
        dot.position = SIMD3(0, height, 0)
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
            material.color = .init(tint: RenderStyle.sensorSpotOutline, texture: .init(texture, sampler: Self.smoothSampler(repeating: false)))
        } else {
            material.color = .init(tint: RenderStyle.sensorSpotOutline)
        }
        material.blending = .transparent(opacity: .init(floatLiteral: min(1, 0.9 + extra)))
        material.writesDepth = false
        let made = ModelEntity(mesh: .generatePlane(width: 1, depth: 1), materials: [material])
        made.name = Self.ringName
        Self.sortOnTheTable(made, .ring)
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
        ghostGlow = parts.glow
        // Review m2: nil, so the first look sets its material with the Reduce Transparency setting.
        ghostLook = nil
        return parts.sensor
    }

    /// Task 116: the sensor as the camera draws it, also used by the guide's test screen: the Aranet4 at its true
    /// size, standing upright on the surface, its screen (local +z) turned to the person. Task 119: a white body, a light
    /// grey screen on its front with a rim of the body round it, a soft shadow and a green or grey glow at its base.
    static func makeSensor(look: CO2GuideModel.Ghost.Look = .green, reduceTransparency: Bool = false)
        -> (sensor: Entity, body: ModelEntity, screen: ModelEntity, glow: ModelEntity) {
        let made = Entity()
        made.name = Self.ghostName
        let width = CO2GuideConstants.sensorWidthMeters
        let thickness = CO2GuideConstants.sensorThicknessMeters
        let box = ModelEntity(mesh: .generateBox(width: width, height: width, depth: thickness, cornerRadius: 0.006, splitFaces: true),
                              materials: Self.ghostBodyMaterials(look, reduceTransparency: reduceTransparency))
        box.position = SIMD3(0, width / 2, 0)
        sortOnTheTable(box, .sensorBody)
        let inset = SensorGhost.screenInsetMeters
        let screenWidth = width - 2 * inset
        let screenHeight = width * 0.55
        let screenMaterial = RenderStyle.unlit(UIColor(white: CGFloat(SensorGhost.screenBrightness), alpha: 1), opacity: SensorGhost.screenOpacity)
        let screen = ModelEntity(mesh: .generateBox(width: screenWidth, height: screenHeight, depth: 0.001, cornerRadius: 0.002),
                                 materials: [screenMaterial])
        // On the front face, in its upper part, as the real one's screen sits above its button.
        screen.position = SIMD3(0, width - inset - screenHeight / 2, thickness / 2 + 0.0006)
        screen.isEnabled = look != .placed
        sortOnTheTable(screen, .sensorScreen)
        var shadowMaterial = UnlitMaterial()
        if let texture = Self.shadowTexture {
            shadowMaterial.color = .init(tint: .black, texture: .init(texture, sampler: smoothSampler(repeating: false)))
        } else {
            shadowMaterial.color = .init(tint: .black)
        }
        shadowMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.3))
        shadowMaterial.writesDepth = false
        let shadow = ModelEntity(mesh: .generatePlane(width: width * 1.5, depth: width * 1.5), materials: [shadowMaterial])
        shadow.position = SIMD3(0, 0.0008, 0)
        sortOnTheTable(shadow, .shadow)
        let glowSize = width * SensorGhost.glowWidthShare
        let glow = ModelEntity(mesh: .generatePlane(width: glowSize, depth: glowSize), materials: [glowMaterial(look)])
        glow.position = SIMD3(0, 0.0012, 0)
        glow.isEnabled = look != .placed
        sortOnTheTable(glow, .glow)
        made.addChild(shadow)
        made.addChild(glow)
        made.addChild(box)
        made.addChild(screen)
        return (made, box, screen, glow)
    }

    /// Task 119: the same white for every look, one shade per face (the box's faces in RealityKit's order: front, top,
    /// back, bottom, right, left) lit from above, so its shape reads without the room's light; solid once placed.
    static func ghostBodyMaterials(_ look: CO2GuideModel.Ghost.Look, reduceTransparency: Bool) -> [UnlitMaterial] {
        let opacity: Float = look == .placed ? 1 : SensorGhost.bodyOpacity(reduceTransparency: reduceTransparency)
        let white = CGFloat(SensorGhost.bodyBrightness)
        return [0.97, 1.04, 0.84, 0.7, 0.86, 0.92].map { (shade: CGFloat) in
            RenderStyle.unlit(UIColor(white: min(white * shade, 1), alpha: 1), opacity: opacity)
        }
    }

    /// Task 119: soft green on the green, soft grey off it.
    static func glowColor(_ look: CO2GuideModel.Ghost.Look) -> UIColor {
        switch look {
        case .green: return UIColor(red: 0.20, green: 0.78, blue: 0.40, alpha: 1)
        case .grey, .placed: return UIColor(white: 0.3, alpha: 1)
        }
    }

    static func glowMaterial(_ look: CO2GuideModel.Ghost.Look) -> UnlitMaterial {
        var material = UnlitMaterial()
        if let texture = glowTexture {
            material.color = .init(tint: glowColor(look), texture: .init(texture, sampler: smoothSampler(repeating: false)))
        } else {
            material.color = .init(tint: glowColor(look))
        }
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        material.writesDepth = false
        return material
    }

    private static func tintGlow(_ glow: ModelEntity, look: CO2GuideModel.Ghost.Look) {
        glow.model?.materials = [glowMaterial(look)]
    }

    /// Task 119: one whole chevron, its own small flat piece facing up, its picture along local +x (the way it points).
    static let chevronMesh: MeshResource? = {
        let length = GuideChevronTrail.lengthMeters, width = GuideChevronTrail.widthMeters
        var descriptor = MeshDescriptor(name: chevronsName)
        descriptor.positions = MeshBuffers.Positions([
            SIMD3(-length / 2, 0, -width / 2), SIMD3(length / 2, 0, -width / 2),
            SIMD3(length / 2, 0, width / 2), SIMD3(-length / 2, 0, width / 2),
        ])
        descriptor.normals = MeshBuffers.Normals(Array(repeating: SIMD3<Float>(0, 1, 0), count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates([SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        // Facing up.
        descriptor.primitives = .triangles([0, 2, 1, 0, 3, 2])
        return try? MeshResource.generate(from: [descriptor])
    }()

    /// Task 116: `overRealThings` draws it over what the camera sees in front of it (no depth test), for the faint copy.
    /// Task 119 (audit S5): sharp up close and calm across a room (mipmaps, a little anisotropy).
    static func chevronMaterial(_ texture: TextureResource, overRealThings: Bool = false) -> UnlitMaterial {
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture, sampler: smoothSampler(repeating: false)))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        // Task 119: the clear corners of a chevron's piece never hide what lies under it (the stand-here mark, the faint
        // copy), so no square shows round a chevron.
        material.writesDepth = false
        if overRealThings { material.readsDepth = false }
        return material
    }

    /// Task 119 (audit S5): linear filtering with mipmaps and a little anisotropy.
    static func smoothSampler(repeating: Bool) -> MaterialParameters.Texture.Sampler {
        var sampler = MaterialParameters.Texture.Sampler()
        sampler.modify { descriptor in
            descriptor.sAddressMode = repeating ? .repeat : .clampToEdge
            descriptor.tAddressMode = .clampToEdge
            descriptor.minFilter = .linear
            descriptor.magFilter = .linear
            descriptor.mipFilter = .linear
            descriptor.maxAnisotropy = 8
        }
        return sampler
    }

    /// Task 119 (audit S5): pictures with every smaller size made, so they stay calm across a room.
    static func texture(_ image: UIImage) -> TextureResource? {
        guard let cgImage = image.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll))
    }

    // MARK: - Pictures, made once

    /// Task 119: one whole chevron filling its piece, pointing along +u (toward the spot): a mid green ">" with a white
    /// rim (audit m8: lighter fill and a wider rim, so it reads on a dark carpet and a light floor alike), clear round it
    /// so the rim never touches the piece's edge. Four times the old picture's pixels (audit S5).
    static let chevronTexture: TextureResource? = {
        let width: CGFloat = 320, height: CGFloat = 256
        let rim: CGFloat = 18
        let margin = rim / 2 + 4
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: margin, y: margin))
            path.addLine(to: CGPoint(x: width * 0.5, y: margin))
            path.addLine(to: CGPoint(x: width - margin, y: height / 2))
            path.addLine(to: CGPoint(x: width * 0.5, y: height - margin))
            path.addLine(to: CGPoint(x: margin, y: height - margin))
            path.addLine(to: CGPoint(x: width * 0.47, y: height / 2))
            path.close()
            UIColor(red: 0.10, green: 0.55, blue: 0.25, alpha: 1).setFill()
            path.fill()
            UIColor.white.setStroke()
            path.lineWidth = rim
            path.lineJoinStyle = .round
            path.stroke()
        }
        return texture(image)
    }()

    /// A white ring on clear, tinted green by the material (audit S5: four times the pixels, with mipmaps).
    private static let ringTexture: TextureResource? = {
        let side: CGFloat = 1024
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let line: CGFloat = 64
            let path = UIBezierPath(ovalIn: CGRect(x: line / 2 + 8, y: line / 2 + 8, width: side - line - 16, height: side - line - 16))
            path.lineWidth = line
            UIColor.white.setStroke()
            path.stroke()
        }
        return texture(image)
    }()

    /// A soft dark round shadow, darkest in the middle.
    private static let shadowTexture: TextureResource? = radialTexture(stops: [(0, 1), (1, 0)])

    /// Task 119: the glow at the sensor's base: brightest just round the sensor's footprint, fading out.
    private static let glowTexture: TextureResource? = radialTexture(stops: [(0, 0.85), (0.3, 1), (0.6, 0.45), (1, 0)])

    /// Task 119 (audit S1): the stand-here mark: a soft filled disc with a brighter rim.
    private static let standTexture: TextureResource? = radialTexture(stops: [(0, 0.35), (0.75, 0.45), (0.86, 1), (1, 0)])

    /// A white round picture on clear whose strength follows `stops` (share of the radius, strength).
    private static func radialTexture(stops: [(CGFloat, CGFloat)]) -> TextureResource? {
        let side: CGFloat = 256
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let colors = stops.map { UIColor.white.withAlphaComponent($0.1).cgColor } as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: stops.map(\.0)) else { return }
            let middle = CGPoint(x: side / 2, y: side / 2)
            context.cgContext.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: side / 2, options: [])
        }
        return texture(image)
    }
}
