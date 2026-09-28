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
                let scene = RoomSceneBuilder.build(geometry: model.geometry, annotations: model.annotations, airflow: model.airflowEstimate)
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
            if let ghost = content.entities.first(where: { $0.name == ReviewPlacementGhost.name }) {
                ReviewPlacementGhost.update(ghost, placement: model.placementSession?.placement, pole: model.placementStandPole, cameraPosition: cameraTransform.translation, viewportHeight: Float(model.viewportSize.height))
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
        for label in cache.labels {
            label.setOrientation(cameraTransform.rotation, relativeTo: nil)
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

    /// The review orients labels itself, so the factory's billboard is removed here.
    func collect(from root: Entity) {
        scaledGroups = []
        labels = []
        var stack = [root]
        while let entity = stack.popLast() {
            if entity.name == AnnotationMarkerFactory.screenScaledName { scaledGroups.append(entity) }
            if entity.name == AnnotationMarkerFactory.labelName {
                entity.components.remove(BillboardComponent.self)
                labels.append(entity)
            }
            stack.append(contentsOf: entity.children)
        }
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

private struct CameraGestureHost: UIViewRepresentable {
    let cameraDescription: String
    let onOrbit: @MainActor (CGPoint) -> Void
    let onPan: @MainActor (CGPoint) -> Void
    let onPinch: @MainActor (CGFloat) -> Void
    let onTap: @MainActor (CGPoint, CGSize) -> Void

    func makeUIView(context: Context) -> CameraGestureView {
        CameraGestureView()
    }

    func updateUIView(_ view: CameraGestureView, context: Context) {
        view.onOrbit = onOrbit
        view.onPan = onPan
        view.onPinch = onPinch
        view.onTap = onTap
        view.accessibilityValue = cameraDescription
    }
}

/// The one owner of every touch on the 3D view. Its delegate lets the three camera recognizers run
/// together, and the handlers keep them apart: the orbit only acts with exactly one finger and
/// cancels itself the moment a second finger lands, so a staggered two-finger touch hands over to
/// pan and pinch instead of blocking them.
final class CameraGestureView: UIView, UIGestureRecognizerDelegate {
    var onOrbit: (@MainActor (CGPoint) -> Void)?
    var onPan: (@MainActor (CGPoint) -> Void)?
    var onPinch: (@MainActor (CGFloat) -> Void)?
    var onTap: (@MainActor (CGPoint, CGSize) -> Void)?

    private let orbitRecognizer = UIPanGestureRecognizer()
    private let twoFingerRecognizer = UIPanGestureRecognizer()
    private let pinchRecognizer = UIPinchGestureRecognizer()
    private let tapRecognizer = UITapGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "review.scene"
        accessibilityLabel = "3D room model"
        accessibilityTraits = .allowsDirectInteraction

        orbitRecognizer.minimumNumberOfTouches = 1
        orbitRecognizer.addTarget(self, action: #selector(handleOrbit(_:)))
        twoFingerRecognizer.minimumNumberOfTouches = 2
        twoFingerRecognizer.maximumNumberOfTouches = 2
        twoFingerRecognizer.addTarget(self, action: #selector(handleTwoFingerPan(_:)))
        pinchRecognizer.addTarget(self, action: #selector(handlePinch(_:)))
        tapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        for recognizer in [orbitRecognizer, twoFingerRecognizer, pinchRecognizer, tapRecognizer] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func handleOrbit(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        guard recognizer.numberOfTouches == 1 else {
            // Toggling isEnabled is UIKit's way to cancel a recognizer that is already running.
            recognizer.isEnabled = false
            recognizer.isEnabled = true
            return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        onOrbit?(translation)
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        onPan?(translation)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        onPinch?(recognizer.scale)
        recognizer.scale = 1
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onTap?(recognizer.location(in: self), bounds.size)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let camera: [UIGestureRecognizer] = [orbitRecognizer, twoFingerRecognizer, pinchRecognizer]
        return camera.contains(gestureRecognizer) && camera.contains(other)
    }
}
