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
    /// Fraction of the camera distance moved per point of two-finger travel, so panning feels the
    /// same whether zoomed in or out.
    private static let panSensitivity: Float = 0.0016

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
                    onPan: { delta in
                        let scale = model.camera.distance * Self.panSensitivity
                        model.pan(deltaRight: -Float(delta.x) * scale, deltaUp: Float(delta.y) * scale)
                    },
                    onPinch: { scale in
                        guard scale > 0 else { return }
                        model.zoom(scale: Float(1 / scale))
                    },
                    onTap: { point, size in handleTap(at: point, in: size) }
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
            let camera = PerspectiveCamera()
            camera.name = Self.cameraName
            camera.camera.fieldOfViewOrientation = .vertical
            camera.camera.fieldOfViewInDegrees = RoomReviewModel.verticalFOVDegrees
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
            content.add(ReviewSuggestionGhosts.make())
            let stands = Entity()
            stands.name = Self.standsName
            content.add(stands)
        } update: { content in
            let cameraTransform = Transform(matrix: model.camera.transformMatrix)
            if let camera = content.entities.first(where: { $0.name == Self.cameraName }) {
                camera.transform = cameraTransform
            }
            guard let holder = content.entities.first(where: { $0.name == Self.holderName }) else { return }
            if cache.builtRevision != model.sceneRevision {
                holder.children.removeAll()
                #if DEBUG
                let start = Date()
                #endif
                let scene = RoomSceneBuilder.build(geometry: model.geometry, annotations: model.annotations, airflow: model.airflowEstimate, furniture: model.furnitureModels, openings: model.openings)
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
            }
            content.entities.first { $0.name == Self.standsName }?.isEnabled = model.isCategoryVisible("samplers")
            for scene in holder.children {
                for category in scene.children {
                    category.isEnabled = model.isCategoryVisible(category.name)
                }
            }
            applyScreenSizing(cameraTransform: cameraTransform)
            let selectedSampler = model.selectedSampler?.id
            for (id, highlight) in cache.selectionHighlights {
                highlight.isEnabled = id == selectedSampler
            }
            if let ghost = content.entities.first(where: { $0.name == ReviewPlacementGhost.name }) {
                ReviewPlacementGhost.update(ghost, placement: model.placementSession?.placement, pole: model.placementStandPole, cameraPosition: cameraTransform.translation, viewportHeight: Float(model.viewportSize.height))
            }
            if let ghosts = content.entities.first(where: { $0.name == ReviewSuggestionGhosts.name }) {
                ReviewSuggestionGhosts.update(ghosts, model: model)
            }
        }
        .background(Color(white: 0.93))
    }

    /// Keeps labels and marker heads a readable size and turns labels to face the screen squarely,
    /// upright on screen even in the top view (a billboard facing a camera straight above spins).
    /// Only children are touched: every marker root keeps its stored transform (spec §24, §176).
    private func applyScreenSizing(cameraTransform: Transform) {
        let cameraPosition = cameraTransform.translation
        let viewportHeight = Float(model.viewportSize.height)
        for group in cache.scaledGroups {
            let distance = simd_distance(cameraPosition, group.position(relativeTo: nil))
            let scale = ReviewMarkerScale.scale(distanceMeters: distance, viewportHeightPoints: viewportHeight, verticalFOVRadians: RoomReviewModel.verticalFOVRadians)
            group.scale = SIMD3<Float>(repeating: scale)
        }
        for label in cache.labels + cache.frontWords {
            label.setOrientation(cameraTransform.rotation, relativeTo: nil)
        }
        spreadLabels(cameraTransform: cameraTransform)
    }

    /// Two labels that would cover each other on screen move apart, upward (`ReviewLabelSpread`),
    /// the one nearer the camera keeping its place. Every label starts from its own place each time,
    /// so a spread never builds up and a label goes back once the other one is out of the way.
    private func spreadLabels(cameraTransform: Transform) {
        let size = model.viewportSize
        guard size.width > 0, size.height > 0 else { return }
        var entries: [(label: Entity, rect: CGRect, depth: Float)] = []
        for label in cache.labels {
            if let base = cache.labelPositions[ObjectIdentifier(label)] { label.position = base }
            guard label.isEnabledInHierarchy else { continue }
            let bounds = label.visualBounds(relativeTo: nil)
            var corners: [CGPoint] = []
            for x in [bounds.min.x, bounds.max.x] {
                for y in [bounds.min.y, bounds.max.y] {
                    for z in [bounds.min.z, bounds.max.z] {
                        guard let point = model.project(SIMD3<Float>(x, y, z)) else { continue }
                        corners.append(CGPoint(x: CGFloat(point.x + 1) / 2 * size.width, y: CGFloat(1 - point.y) / 2 * size.height))
                    }
                }
            }
            guard corners.count == 8, let minX = corners.map(\.x).min(), let maxX = corners.map(\.x).max(),
                  let minY = corners.map(\.y).min(), let maxY = corners.map(\.y).max() else { continue }
            entries.append((label, CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY), simd_distance(cameraTransform.translation, bounds.center)))
        }
        entries.sort { $0.depth < $1.depth }
        let shifts = ReviewLabelSpread.upwardShifts(for: entries.map(\.rect))
        let up = cameraTransform.rotation.act(SIMD3<Float>(0, 1, 0))
        let tanHalf = tan(RoomReviewModel.verticalFOVRadians / 2)
        for (entry, shift) in zip(entries, shifts) where shift > 0 {
            let metersPerPoint = 2 * entry.depth * tanHalf / Float(size.height)
            entry.label.setPosition(entry.label.position(relativeTo: nil) + up * Float(shift) * metersPerPoint, relativeTo: nil)
        }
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
    /// Each label's own place in its parent, before any spreading.
    var labelPositions: [ObjectIdentifier: SIMD3<Float>] = [:]
    /// A sampler model's selection ring and dot, by sampler ID.
    var selectionHighlights: [UUID: Entity] = [:]

    /// The review orients labels itself, so the factory's billboard is removed here.
    func collect(from root: Entity) {
        scaledGroups = []
        labels = []
        frontWords = []
        labelPositions = [:]
        selectionHighlights = [:]
        var stack = [root]
        while let entity = stack.popLast() {
            if entity.name == AnnotationMarkerFactory.screenScaledName { scaledGroups.append(entity) }
            if entity.name == AnnotationMarkerFactory.selectionHighlightName, let id = Self.annotationID(above: entity) {
                selectionHighlights[id] = entity
            }
            if entity.name == SamplerFacingArrow.frontLabelName {
                entity.components.remove(BillboardComponent.self)
                frontWords.append(entity)
            }
            if entity.name == AnnotationMarkerFactory.labelName {
                entity.components.remove(BillboardComponent.self)
                labels.append(entity)
                labelPositions[ObjectIdentifier(entity)] = entity.position
            }
            stack.append(contentsOf: entity.children)
        }
    }

    /// The nearest ancestor named with an annotation UUID, which is the marker root.
    private static func annotationID(above entity: Entity) -> UUID? {
        var current = entity.parent
        while let candidate = current {
            if let id = UUID(uuidString: candidate.name) { return id }
            current = candidate.parent
        }
        return nil
    }
}

/// Invisible accessibility elements at each sampler's and vent's projected screen point, so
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
                marker(position: hvac.transform.position, label: "\(name) vent", identifier: "review.marker.\(name)", id: hvac.id)
            }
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
}
