import SwiftUI
import RealityKit
import UIKit
import IndoorAirMapperCore

/// The 3D model view: a non-AR `RealityView` whose virtual camera follows `model.camera` (D7).
/// One finger orbits, a pinch zooms, two fingers pan, and a tap on a marker selects it.
struct ReviewSceneView: View {
    let model: RoomReviewModel

    @State private var cache = SceneCache()

    private static let cameraName = "reviewCamera"
    private static let holderName = "sceneHolder"
    /// Radians of orbit per point of finger travel.
    private static let orbitSensitivity: Float = 0.008
    /// Fraction of the camera distance moved per point of two-finger travel, so panning feels the
    /// same whether zoomed in or out.
    private static let panSensitivity: Float = 0.0016

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            let camera = PerspectiveCamera()
            camera.name = Self.cameraName
            // Horizontal, because the scene area is usually taller than wide (the side panel takes
            // width) and a vertical field of view would crop the long walls of the room.
            camera.camera.fieldOfViewOrientation = .horizontal
            camera.camera.fieldOfViewInDegrees = 60
            content.add(camera)

            let light = DirectionalLight()
            light.light.intensity = 2500
            light.look(at: .zero, from: SIMD3<Float>(3, 8, 5), relativeTo: nil)
            content.add(light)

            let holder = Entity()
            holder.name = Self.holderName
            content.add(holder)
        } update: { content in
            if let camera = content.entities.first(where: { $0.name == Self.cameraName }) {
                camera.transform = Transform(matrix: model.camera.transformMatrix)
            }
            guard let holder = content.entities.first(where: { $0.name == Self.holderName }) else { return }
            if cache.builtRevision != model.sceneRevision {
                holder.children.removeAll()
                holder.addChild(RoomSceneBuilder.build(geometry: model.geometry, annotations: model.annotations, airflow: model.airflowEstimate))
                cache.builtRevision = model.sceneRevision
            }
            for scene in holder.children {
                for category in scene.children {
                    category.isEnabled = model.isCategoryVisible(category.name)
                }
            }
        }
        .background(Color(white: 0.93))
        .gesture(SpatialTapGesture().targetedToAnyEntity().onEnded { value in
            select(value.entity)
        })
        .gesture(CameraPanRecognizer(touches: 1) { delta in
            model.camera.orbit(deltaAzimuth: -Float(delta.x) * Self.orbitSensitivity, deltaElevation: Float(delta.y) * Self.orbitSensitivity)
        })
        .gesture(CameraPanRecognizer(touches: 2) { delta in
            let scale = model.camera.distance * Self.panSensitivity
            model.camera.pan(deltaRight: -Float(delta.x) * scale, deltaUp: Float(delta.y) * scale)
        })
        .gesture(CameraPinchRecognizer { scale in
            guard scale > 0 else { return }
            model.camera.zoom(scale: Float(1 / scale))
        })
        .accessibilityElement()
        .accessibilityLabel("3D room model")
        .accessibilityIdentifier("review.scene")
    }

    /// Taps can land on any child of a marker (its label, stem, or plate), so walk up to the
    /// entity that is named with an annotation UUID.
    private func select(_ entity: Entity) {
        var current: Entity? = entity
        while let candidate = current {
            if let id = UUID(uuidString: candidate.name) {
                model.select(annotationID: id)
                return
            }
            current = candidate.parent
        }
    }
}

/// Remembers which scene revision is on screen, outside of SwiftUI's diffing.
@MainActor private final class SceneCache {
    var builtRevision = -1
}

/// A pan with an exact finger count. UIKit is used because SwiftUI has no two-finger drag, and a
/// SwiftUI one-finger drag would also fire during a two-finger pan or a pinch.
private struct CameraPanRecognizer: UIGestureRecognizerRepresentable {
    let touches: Int
    let onChange: @MainActor (CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.minimumNumberOfTouches = touches
        recognizer.maximumNumberOfTouches = touches
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .changed, recognizer.numberOfTouches == touches else { return }
        let translation = recognizer.translation(in: recognizer.view)
        recognizer.setTranslation(.zero, in: recognizer.view)
        onChange(translation)
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> CameraGestureDelegate {
        CameraGestureDelegate()
    }
}

private struct CameraPinchRecognizer: UIGestureRecognizerRepresentable {
    let onChange: @MainActor (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let recognizer = UIPinchGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        guard recognizer.state == .changed else { return }
        onChange(recognizer.scale)
        recognizer.scale = 1
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> CameraGestureDelegate {
        CameraGestureDelegate()
    }
}

/// Pinch and two-finger pan may run together (a natural "zoom while sliding"), but neither may run
/// together with the one-finger orbit, so the gestures never fight.
final class CameraGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !isOrbit(gestureRecognizer) && !isOrbit(other)
    }

    private func isOrbit(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
        return pan.maximumNumberOfTouches == 1
    }
}
