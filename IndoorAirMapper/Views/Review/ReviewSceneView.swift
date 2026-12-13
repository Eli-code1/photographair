import SwiftUI
import RealityKit
import UIKit
import IndoorAirMapperCore

/// The 3D model view: a non-AR `RealityView` whose virtual camera follows `model.camera` (D7).
/// All touches go to one transparent UIKit view on top (`CameraGestureView`), which owns every
/// camera gesture and the marker tap, so no two gesture systems compete for the same touches.
struct ReviewSceneView: View {
    let model: RoomReviewModel

    @State private var cache = SceneCache()

    private static let cameraName = "reviewCamera"
    private static let holderName = "sceneHolder"
    private static let standsName = "standsHolder"
    /// Radians of orbit per point of finger travel.
    private static let orbitSensitivity: Float = 0.008

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                realityView
                CameraGestureHost(
                    accessibilityIdentifier: "review.scene",
                    accessibilityLabel: "3D room model",
                    cameraDescription: model.cameraDescription,
                    onOrbit: { delta in
                        model.orbit(deltaAzimuth: -Float(delta.x) * Self.orbitSensitivity, deltaElevation: Float(delta.y) * Self.orbitSensitivity)
                    },
                    // Task 151: the spot under two fingers stays under them: a pinch zooms toward it and a drag moves it with them.
                    onPan: { delta in model.pan(byPoints: delta) },
                    onPinch: { scale in
                        guard scale > 0 else { return }
                        model.zoom(scale: Float(1 / scale))
                    },
                    onPinchAt: { scale, point, size in
                        guard scale > 0 else { return }
                        model.zoom(scale: Float(1 / scale), at: point, in: size)
                    },
                    onTwoFingerBegin: { point, size in model.beginTwoFingerGesture(at: point, in: size) },
                    onTwoFingerEnd: { model.endTwoFingerGesture() },
                    onTap: { point, size in handleTap(at: point, in: size) },
                    shouldBeginDrag: { point, size in model.beginGhostDrag(at: point, in: size) },
                    onDrag: { point, size in model.dragGhost(to: point, in: size) },
                    onDragEnd: { model.endGhostDrag() },
                    shouldBeginTurn: { model.beginHandTurn() },
                    onTurn: { rotation in model.handTurn(screenRotation: Float(rotation)) },
                    onTurnEnd: { Task { await model.endHandTurn() } },
                    onTurnCancel: { model.cancelHandTurn() },
                    // Task 141: the middle of the view, and steps that turn and zoom it, for VoiceOver and Switch Control.
                    accessibilityActionNames: CameraAccessibility.reviewActionNames(isPlacing: model.placementSession != nil),
                    onAccessibilityAction: { model.performReviewAccessibilityAction($0) }
                )
                ReviewMarkerAccessibilityLayer(model: model, size: geometry.size)
            }
            .onAppear { model.updateViewport(geometry.size) }
            .onChange(of: geometry.size) { _, size in model.updateViewport(size) }
        }
    }

    private var realityView: some View {
        RealityView { content in
            content.camera = .virtual
            // A plain entity, so "Top" can swap its perspective for an orthographic camera (task 45).
            let camera = Entity()
            camera.name = Self.cameraName
            camera.components.set(Self.perspectiveComponent)
            content.add(camera)

            let light = DirectionalLight()
            light.light.intensity = 2500
            light.look(at: .zero, from: SIMD3<Float>(3, 8, 5), relativeTo: nil)
            content.add(light)

            let holder = Entity()
            holder.name = Self.holderName
            content.add(holder)
            cache.holder = holder
            content.add(ReviewPlacementGhost.make())
            content.add(CeilingPlanRenderer.make())
            content.add(ReviewSuggestionGhosts.make())
            let stands = Entity()
            stands.name = Self.standsName
            content.add(stands)
        } update: { content in
            let cameraTransform = Transform(matrix: model.camera.transformMatrix)
            if let camera = content.entities.first(where: { $0.name == Self.cameraName }) {
                applyProjection(to: camera, cameraTransform: cameraTransform)
            }
            guard let holder = content.entities.first(where: { $0.name == Self.holderName }) else { return }
            if cache.builtRevision != model.sceneRevision {
                holder.children.removeAll()
                #if DEBUG
                let start = Date()
                #endif
                let scene = RoomSceneBuilder.build(geometry: model.geometry, annotations: model.annotations, airflow: model.airflowEstimate, furniture: model.furnitureModels, openings: model.openings, co2Sensors: model.co2SensorSpots)
                #if DEBUG
                // Read from the owner's iPad to decide whether scene building must move further off the main actor.
                let milliseconds = Int(Date().timeIntervalSince(start) * 1000)
                let objectCount = model.geometry?.objects.count ?? 0
                AppLog.app.info("Review scene built in \(milliseconds, privacy: .public) ms with \(objectCount, privacy: .public) objects")
                #endif
                holder.addChild(scene)
                cache.collect(from: scene)
                cache.builtRevision = model.sceneRevision
                if let stands = content.entities.first(where: { $0.name == Self.standsName }) {
                    rebuildStands(in: stands)
                }
                if let ceiling = content.entities.first(where: { $0.name == CeilingPlanRenderer.name }), let geometry = model.geometry {
                    CeilingPlanRenderer.rebuild(ceiling, plan: CeilingPlan.plan(geometry: geometry, hvac: model.annotations.hvac), geometry: geometry, hvac: model.annotations.hvac)
                }
            }
            content.entities.first { $0.name == CeilingPlanRenderer.name }?.isEnabled = model.isCeilingTarget
            content.entities.first { $0.name == Self.standsName }?.isEnabled = model.isCategoryVisible("samplers")
            for scene in holder.children {
                for category in scene.children {
                    // Task 45: furniture and chairs are hidden or faint piece by piece.
                    category.isEnabled = Self.furnitureCategories.contains(category.name) || model.isCategoryVisible(category.name)
                }
            }
            applyFurnitureLook()
            applyScreenSizing(cameraTransform: cameraTransform)
            let selectedSampler = model.selectedSampler?.id
            for (id, highlight) in cache.selectionHighlights {
                highlight.isEnabled = id == selectedSampler
            }
            // Task b85: the door or window open in the inspector lights up, and only while it is.
            let litOpening = model.litOpeningID
            for (id, highlight) in cache.openingHighlights {
                highlight.isEnabled = id == litOpening
            }
            applyTurnPreview(in: holder, selected: selectedSampler)
            if let ghost = content.entities.first(where: { $0.name == ReviewPlacementGhost.name }) {
                ReviewPlacementGhost.update(ghost, placement: model.placementSession?.placement, pole: model.placementStandPole, apparentDistance: model.apparentDistance(to:), viewportHeight: Float(model.viewportSize.height), cameraRotation: cameraTransform.rotation)
            }
            if let ghosts = content.entities.first(where: { $0.name == ReviewSuggestionGhosts.name }) {
                ReviewSuggestionGhosts.update(ghosts, model: model)
            }
        }
        .background(Color(white: 0.93))
    }

    /// Task 45: a selected sampler turns on screen with the fingers, "Front" arrow and all, before
    /// the turn is saved. The marker's own transform comes back when the turn ends or the scene
    /// is rebuilt with the saved one.
    private func applyTurnPreview(in holder: Entity, selected: UUID?) {
        let radians = model.selectedTurnPreviewRadians
        if let (id, original) = cache.turnPreview, id != selected || radians == 0 {
            holder.findEntity(named: id.uuidString)?.transform = original
            cache.turnPreview = nil
        }
        guard radians != 0, let selected, let marker = holder.findEntity(named: selected.uuidString) else { return }
        if cache.turnPreview == nil { cache.turnPreview = (selected, marker.transform) }
        guard let original = cache.turnPreview?.1 else { return }
        var turned = original
        turned.rotation = simd_quatf(angle: radians, axis: SIMD3<Float>(0, 1, 0)) * original.rotation
        marker.transform = turned
    }

    private static let furnitureCategories: Set<String> = ["furniture", "chairs"]

    /// Each piece hidden, faint (see-through, no icon plate), or as it is (`FurnitureLookRule`).
    /// Worked out again only when the room, the switches, or the ceiling target change.
    private func applyFurnitureLook() {
        let key = SceneCache.FurnitureLookKey(revision: model.sceneRevision, visibility: model.visibility, ceilingIsTarget: model.isCeilingTarget)
        guard cache.furnitureLookKey != key else { return }
        cache.furnitureLookKey = key
        let drawings = model.furnitureDrawings
        for entity in cache.furnitureEntities {
            guard let id = UUID(uuidString: String(entity.name.dropFirst(RoomSceneBuilder.objectNamePrefix.count))) else { continue }
            let drawing = drawings[id] ?? .normal
            entity.isEnabled = drawing != .hidden
            if drawing == .faint {
                entity.components.set(OpacityComponent(opacity: FurnitureLookRule.faintOpacity))
            } else {
                entity.components.remove(OpacityComponent.self)
            }
            entity.children.first { $0.name == RoomSceneBuilder.objectIconName }?.isEnabled = FurnitureLookRule.showsIcon(drawing)
        }
    }

    private static var perspectiveComponent: PerspectiveCameraComponent {
        PerspectiveCameraComponent(near: 0.01, far: 500, fieldOfViewInDegrees: RoomReviewModel.verticalFOVDegrees)
    }

    /// "Top" without perspective (task 45): RealityKit's orthographic camera, standing back along
    /// the view so zooming in never cuts the ceiling away (`ReviewCameraFraming`).
    private func applyProjection(to camera: Entity, cameraTransform: Transform) {
        switch model.projection {
        case .perspective:
            if camera.components.has(OrthographicCameraComponent.self) {
                camera.components.remove(OrthographicCameraComponent.self)
                camera.components.set(Self.perspectiveComponent)
            }
            camera.transform = cameraTransform
        case .orthographic:
            if camera.components.has(PerspectiveCameraComponent.self) {
                camera.components.remove(PerspectiveCameraComponent.self)
            }
            var orthographic = OrthographicCameraComponent()
            orthographic.near = 0.01
            orthographic.far = 500
            orthographic.scaleDirection = .vertical
            orthographic.scale = ReviewCameraFraming.orthographicScale(camera: model.camera, verticalFOVRadians: RoomReviewModel.verticalFOVRadians)
            camera.components.set(orthographic)
            var standingBack = cameraTransform
            standingBack.translation = ReviewCameraFraming.orthographicCameraPosition(camera: model.camera)
            camera.transform = standingBack
        }
    }

    /// Keeps labels and marker heads a readable size and turns labels to face the screen squarely,
    /// upright on screen even in the top view (a billboard facing a camera straight above spins).
    /// Only children are touched: every marker root keeps its stored transform (spec §24, §176).
    private func applyScreenSizing(cameraTransform: Transform) {
        let viewportHeight = Float(model.viewportSize.height)
        for group in cache.scaledGroups {
            let distance = model.apparentDistance(to: group.position(relativeTo: nil))
            let scale = ReviewMarkerScale.scale(distanceMeters: distance, viewportHeightPoints: viewportHeight, verticalFOVRadians: RoomReviewModel.verticalFOVRadians)
            group.scale = SIMD3<Float>(repeating: scale)
        }
        for label in cache.labels + cache.frontWords + cache.co2SensorLabels {
            label.setOrientation(cameraTransform.rotation, relativeTo: nil)
        }
        spreadLabels(cameraTransform: cameraTransform)
        placeCO2SensorLabels(cameraTransform: cameraTransform)
    }

    /// A sensor's label goes beside its dot as seen on screen, also in the top view, where a label
    /// above it in the room would cover it, on a side free of other labels (`CO2SensorLabelPlace`).
    /// Runs after the spreading, so it sees the other labels where they ended up.
    private func placeCO2SensorLabels(cameraTransform: Transform) {
        let size = model.viewportSize
        guard !cache.co2SensorLabels.isEmpty, size.width > 0, size.height > 0 else { return }
        func metersPerPoint(at point: SIMD3<Float>) -> Float {
            ReviewCameraFraming.metersPerPoint(atDistance: simd_distance(cameraTransform.translation, point), camera: model.camera, viewportHeightPoints: Float(size.height), verticalFOVRadians: RoomReviewModel.verticalFOVRadians, projection: model.projection)
        }
        func screenPoint(_ point: SIMD3<Float>) -> CGPoint? {
            model.project(point).map { CGPoint(x: CGFloat($0.x + 1) / 2 * size.width, y: CGFloat(1 - $0.y) / 2 * size.height) }
        }
        /// The label's size on screen, measured in its own turned space so it is the real plate.
        func screenSize(of label: Entity, meters: Float) -> CGSize {
            let extents = label.visualBounds(relativeTo: label).extents * label.scale(relativeTo: nil).x
            return CGSize(width: CGFloat(extents.x / meters), height: CGFloat(extents.y / meters))
        }
        var occupied: [CGRect] = cache.labels.compactMap { label in
            guard label.isEnabledInHierarchy else { return nil }
            let center = label.visualBounds(relativeTo: nil).center
            guard let point = screenPoint(center) else { return nil }
            let labelSize = screenSize(of: label, meters: metersPerPoint(at: center))
            return CGRect(x: point.x - labelSize.width / 2, y: point.y - labelSize.height / 2, width: labelSize.width, height: labelSize.height)
        }
        let up = cameraTransform.rotation.act(SIMD3<Float>(0, 1, 0))
        let right = cameraTransform.rotation.act(SIMD3<Float>(1, 0, 0))
        for label in cache.co2SensorLabels where label.isEnabledInHierarchy {
            guard let head = label.parent else { continue }
            let dotPosition = head.position(relativeTo: nil)
            guard let dot = screenPoint(dotPosition) else { continue }
            let meters = metersPerPoint(at: dotPosition)
            let dotRadius = CGFloat(AnnotationMarkerFactory.co2SensorEdgeRadius * head.scale.x / meters)
            let place = CO2SensorLabelPlace.rect(dot: dot, dotRadius: dotRadius, labelSize: screenSize(of: label, meters: meters), occupied: occupied)
            occupied.append(place)
            let shift = right * Float(place.midX - dot.x) * meters - up * Float(place.midY - dot.y) * meters
            label.setPosition(dotPosition + shift, relativeTo: nil)
        }
    }

    /// Two labels that would cover each other on screen move apart, upward (`ReviewLabelSpread`),
    /// the one nearer the camera keeping its place. Every label starts from its own place each time,
    /// so a spread never builds up and a label goes back once the other one is out of the way.
    private func spreadLabels(cameraTransform: Transform) {
        let size = model.viewportSize
        guard size.width > 0, size.height > 0 else { return }
        var entries: [(label: Entity, rect: CGRect, depth: Float, lift: CGFloat)] = []
        for label in cache.labels {
            if let base = cache.labelPositions[ObjectIdentifier(label)] { label.position = base }
            guard label.isEnabledInHierarchy else { continue }
            // Task 103: the label's own four corners (it faces the camera), not the world box around it, which seen
            // from above is much taller than the label and made labels move away from ones they did not cover.
            let local = label.visualBounds(relativeTo: label)
            var corners: [CGPoint] = []
            for x in [local.min.x, local.max.x] {
                for y in [local.min.y, local.max.y] {
                    let world = label.convert(position: SIMD3<Float>(x, y, local.center.z), to: nil)
                    guard let point = model.project(world) else { continue }
                    corners.append(CGPoint(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height))
                }
            }
            guard corners.count == 4, let minX = corners.map(\.x).min(), let maxX = corners.map(\.x).max(),
                  let minY = corners.map(\.y).min(), let maxY = corners.map(\.y).max() else { continue }
            let center = label.convert(position: local.center, to: nil)
            var rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            // Task 103: a vent's label clears its own plate as drawn on screen first.
            var lift: CGFloat = 0
            if let plate = Self.ventPlate(of: label), let plateRect = screenRect(of: plate, size: size) {
                lift = ReviewLabelSpread.liftAboveOwnMark(label: rect, mark: plateRect)
                rect = rect.offsetBy(dx: 0, dy: -lift)
            }
            entries.append((label, rect, simd_distance(cameraTransform.translation, center), lift))
        }
        // Task 103: vent labels keep their place, just above their own plates; the other labels move around them.
        let ventIDs = Set(model.annotations.hvac.map(\.id))
        let order = ReviewLabelSpread.placingOrder(depths: entries.map(\.depth), keepsPlace: entries.map { SceneCache.annotationID(above: $0.label).map(ventIDs.contains) ?? false })
        entries = order.map { entries[$0] }
        let shifts = ReviewLabelSpread.upwardShifts(for: entries.map(\.rect))
        let up = cameraTransform.rotation.act(SIMD3<Float>(0, 1, 0))
        for (entry, spreadShift) in zip(entries, shifts) where spreadShift + entry.lift > 0 {
            let shift = spreadShift + entry.lift
            let metersPerPoint = ReviewCameraFraming.metersPerPoint(atDistance: entry.depth, camera: model.camera, viewportHeightPoints: Float(size.height), verticalFOVRadians: RoomReviewModel.verticalFOVRadians, projection: model.projection)
            entry.label.setPosition(entry.label.position(relativeTo: nil) + up * Float(shift) * metersPerPoint, relativeTo: nil)
        }
    }

    /// The plate of the vent a label belongs to, or nil for any other label.
    private static func ventPlate(of label: Entity) -> Entity? {
        var current = label.parent
        while let candidate = current {
            if UUID(uuidString: candidate.name) != nil {
                return candidate.children.first { $0.name == AnnotationMarkerFactory.ventPlateName }
            }
            current = candidate.parent
        }
        return nil
    }

    /// An entity's box (its own eight corners) on screen, in points, y down.
    private func screenRect(of entity: Entity, size: CGSize) -> CGRect? {
        let local = entity.visualBounds(relativeTo: entity)
        var points: [CGPoint] = []
        for x in [local.min.x, local.max.x] {
            for y in [local.min.y, local.max.y] {
                for z in [local.min.z, local.max.z] {
                    guard let point = model.project(entity.convert(position: SIMD3<Float>(x, y, z), to: nil)) else { return nil }
                    points.append(CGPoint(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height))
                }
            }
        }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(), let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Stand poles under saved samplers with a gap below them. Kept out of the room scene, which
    /// another part of the app builds; they are drawn only and never stored.
    private func rebuildStands(in holder: Entity) {
        holder.children.removeAll()
        for (_, pole) in model.savedStandPoles {
            let entity = ReviewStandPole.make()
            ReviewStandPole.update(entity, pole: pole, relativeTo: .zero)
            holder.addChild(entity)
        }
    }

    /// While placing, a tap goes to the room model (markers are ignored); otherwise it selects a marker.
    private func handleTap(at point: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let normalized = SIMD2<Float>(Float(point.x / size.width) * 2 - 1, 1 - Float(point.y / size.height) * 2)
        if model.placementSession != nil {
            model.placementTap(normalized: normalized)
        } else {
            selectMarker(atNormalized: normalized)
        }
    }

    /// A tap is hit tested against the markers' RealityKit collision shapes along the camera ray
    /// through the tapped point, then walks up to the entity named with an annotation UUID.
    private func selectMarker(atNormalized normalized: SIMD2<Float>) {
        guard let scene = cache.holder?.scene else { return }
        let ray = model.ray(throughNormalized: normalized)
        let hits = scene.raycast(origin: ray.origin, direction: ray.direction, length: 200, query: .nearest, mask: .all, relativeTo: nil)
        var current: Entity? = hits.first?.entity
        // Task 30: a door or window is named "surface-<uuid>" and opens its own inspector.
        if let hit = current, let surfaceID = OpeningRenderer.surfaceID(of: hit) {
            model.selectOpening(surfaceID)
            return
        }
        while let candidate = current {
            if let id = UUID(uuidString: candidate.name) {
                model.select(annotationID: id)
                return
            }
            current = candidate.parent
        }
        // Task b85: a tap that finds nothing closes a door's or window's panel, and its light goes.
        model.clearOpeningSelection()
    }
}

/// What is on screen right now, kept outside SwiftUI's diffing.
@MainActor private final class SceneCache {
    var builtRevision = -1
    var holder: Entity?
    var scaledGroups: [Entity] = []
    var labels: [Entity] = []
    /// The "Front" words at the tips of facing arrows: turned to the screen, but never moved apart
    /// from the other labels, because they belong at their arrow.
    var frontWords: [Entity] = []
    /// The names of placed CO2 sensors: kept by their dots, and never moving the labels of samplers
    /// and vents, which stay where they are in a room without a sensor.
    var co2SensorLabels: [Entity] = []
    /// Each label's own place in its parent, before any spreading.
    var labelPositions: [ObjectIdentifier: SIMD3<Float>] = [:]
    /// A sampler model's selection ring and dot, by sampler ID.
    var selectionHighlights: [UUID: Entity] = [:]
    /// Each door's and window's light, by surface ID (task b85).
    var openingHighlights: [UUID: Entity] = [:]
    /// The selected sampler turned by two fingers, with the transform it has in the scene.
    var turnPreview: (UUID, Transform)?
    /// Every drawn piece of furniture, and what its look was last worked out for.
    var furnitureEntities: [Entity] = []
    var furnitureLookKey: FurnitureLookKey?

    struct FurnitureLookKey: Equatable {
        var revision: Int
        var visibility: ReviewLayerVisibility
        var ceilingIsTarget: Bool
    }

    /// The review orients labels itself, so the factory's billboard is removed here.
    func collect(from root: Entity) {
        scaledGroups = []
        labels = []
        frontWords = []
        co2SensorLabels = []
        labelPositions = [:]
        selectionHighlights = [:]
        openingHighlights = [:]
        turnPreview = nil
        furnitureEntities = []
        furnitureLookKey = nil
        var stack = [root]
        while let entity = stack.popLast() {
            if entity.name.hasPrefix(RoomSceneBuilder.objectNamePrefix) { furnitureEntities.append(entity) }
            if entity.name == AnnotationMarkerFactory.screenScaledName { scaledGroups.append(entity) }
            if entity.name == AnnotationMarkerFactory.selectionHighlightName, let id = Self.annotationID(above: entity) {
                selectionHighlights[id] = entity
            }
            if entity.name == OpeningRenderer.highlightName, let parent = entity.parent, let id = OpeningRenderer.surfaceID(of: parent) {
                openingHighlights[id] = entity
            }
            if entity.name == SamplerFacingArrow.frontLabelName {
                entity.components.remove(BillboardComponent.self)
                frontWords.append(entity)
            }
            if entity.name == AnnotationMarkerFactory.labelName {
                entity.components.remove(BillboardComponent.self)
                if entity.parent?.parent?.name.hasPrefix(AnnotationMarkerFactory.co2SensorNamePrefix) == true {
                    co2SensorLabels.append(entity)
                } else {
                    labels.append(entity)
                    labelPositions[ObjectIdentifier(entity)] = entity.position
                }
            }
            stack.append(contentsOf: entity.children)
        }
    }

    /// The nearest ancestor named with an annotation UUID, which is the marker root.
    static func annotationID(above entity: Entity) -> UUID? {
        var current = entity.parent
        while let candidate = current {
            if let id = UUID(uuidString: candidate.name) { return id }
            current = candidate.parent
        }
        return nil
    }
}

/// Invisible accessibility elements at each sampler's, vent's and placed CO2 sensor's projected screen point, so
/// VoiceOver users can reach markers. They do not take touches: a tap at their position goes to
/// the gesture view underneath and through the same hit test as any other tap.
private struct ReviewMarkerAccessibilityLayer: View {
    let model: RoomReviewModel
    let size: CGSize

    var body: some View {
        ZStack {
            ForEach(model.annotations.samplers) { sampler in
                marker(position: sampler.transform.position, label: "Sampler \(sampler.samplerID)", identifier: "review.marker.\(sampler.samplerID)", id: sampler.id)
            }
            ForEach(model.annotations.hvac) { hvac in
                let name = ReviewInspectorFormatter.ventName(hvac.id, in: model.annotations.hvac)
                // Review of task 103 (minor 2): on the drawn plate, so a tap on the marker lands on the plate.
                marker(position: model.drawnVentPoint(hvac), label: "\(name) vent", identifier: "review.marker.\(name)", id: hvac.id)
            }
            if model.isCategoryVisible("co2Sensors") {
                ForEach(Array(model.co2SensorSpots.enumerated()), id: \.element.id) { index, spot in
                    sensorMarker(position: spot.position.simd, identifier: "review.co2Sensor.\(index)")
                }
            }
            #if DEBUG
            // Task b85: what the scene draws, for UI tests only (they can't see pixels): the door
            // or window lit up, and the objects drawn.
            debugValue("review.debug.litOpening", label: "lit door or window", value: model.litOpeningDescription)
            debugValue("review.debug.drawnObjects", label: "drawn objects", value: drawnObjectsDescription)
            #endif
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func marker(position: SIMD3<Float>, label: String, identifier: String, id: UUID) -> some View {
        if model.isLoaded, let point = model.project(position), abs(point.x) <= 1, abs(point.y) <= 1 {
            Color.clear
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .position(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height)
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(identifier)
                .accessibilityAction { model.select(annotationID: id) }
        }
    }

    #if DEBUG
    private func debugValue(_ identifier: String, label: String, value: String) -> some View {
        Color.clear
            .frame(width: 4, height: 4)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityIdentifier(identifier)
    }

    /// "Storage, Table": the names of the objects drawn (not hidden), once each, in name order.
    private var drawnObjectsDescription: String {
        guard model.isLoaded else { return "" }
        let drawings = model.furnitureDrawings
        let names = (model.geometry?.objects ?? [])
            .filter { drawings[$0.id] != .hidden }
            .map { RoomObjectPresentation.forCategory($0.category).displayName }
        return Set(names).sorted().joined(separator: ", ")
    }
    #endif

    /// A placed CO2 sensor can be read but not selected, so it isn't a button and has no action.
    @ViewBuilder
    private func sensorMarker(position: SIMD3<Float>, identifier: String) -> some View {
        if model.isLoaded, let point = model.project(position), abs(point.x) <= 1, abs(point.y) <= 1 {
            Color.clear
                .frame(width: 44, height: 44)
                .position(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height)
                .accessibilityElement()
                .accessibilityLabel(CO2SessionText.sensorMarker)
                .accessibilityIdentifier(identifier)
        }
    }
}
