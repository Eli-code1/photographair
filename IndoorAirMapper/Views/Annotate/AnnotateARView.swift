import ARKit
import Combine
import IndoorAirMapperCore
import RealityKit
import SwiftUI
import UIKit

/// The live camera view with a marker for every saved annotation of the room.
struct AnnotateARView: UIViewRepresentable {
    let model: AnnotateModel
    let session: ARSession
    // Read in the parent's body and passed in, so SwiftUI calls updateUIView when they change.
    let markerRevision: Int
    let mode: AnnotateModel.Mode
    let measurement: MeasurementSession
    let sheet: AnnotateModel.Sheet?
    /// False while the frame is not verified: no marker is drawn then, because markers in the
    /// wrong place look right and are not.
    let showsMarkers: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RoomPlan and annotations must share one ARSession (spec §7, §144). This must be false
        // BEFORE the session is assigned: otherwise RealityKit runs its own configuration on it,
        // which starts a new world frame, and every position placed afterwards would no longer
        // line up with the scanned room (docs/AR-SESSION-RULES.md rule 3).
        arView.automaticallyConfigureSession = false
        arView.session = session
        arView.renderOptions.insert(.disableMotionBlur)
        arView.environment.sceneUnderstanding.options = []
        context.coordinator.attach(to: arView)
        return arView
    }

    func updateUIView(_ arView: ARView, context: Context) {
        context.coordinator.model = model
        context.coordinator.setMarkersShown(showsMarkers)
        context.coordinator.syncMarkers()
    }

    static func dismantleUIView(_ arView: ARView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject {
        var model: AnnotateModel
        private weak var arView: ARView?
        /// World-anchored at the identity, so a marker's transform is its stored world transform.
        private let markerAnchor = AnchorEntity(world: matrix_identity_float4x4)
        /// Points and lines of a placement that is not saved yet.
        private let previewRoot = Entity()
        private var renderedRevision = -1
        private var renderedPreview: PreviewState?
        private var updateSubscription: (any Cancellable)?
        private var lastLabelUpdate: TimeInterval = 0

        /// What the preview shows. Compared, so it is rebuilt only when it changes.
        private struct PreviewState: Equatable {
            var points: [SIMD3<Float>]
        }

        init(model: AnnotateModel) {
            self.model = model
        }

        func attach(to arView: ARView) {
            self.arView = arView
            markerAnchor.addChild(previewRoot)
            arView.scene.addAnchor(markerAnchor)
            arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
            #if DEBUG
            model.debugHooks = AnnotateModel.DebugHooks(
                markerWorldTransforms: { [weak self] in self?.markerWorldTransforms() ?? [:] },
                screenPoint: { [weak self] in self?.arView?.project($0) },
                screenPointForImagePoint: { [weak self] in self?.screenPoint(forImagePoint: $0) },
                tap: { [weak self] in self?.selectMarker(at: $0) }
            )
            #endif
            updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
                MainActor.assumeIsolated { self?.sceneDidUpdate() }
            }
            syncMarkers()
        }

        func detach() {
            updateSubscription?.cancel()
            updateSubscription = nil
            arView?.scene.removeAnchor(markerAnchor)
        }

        /// Hides every marker and preview while the frame is not verified, and rebuilds them from
        /// the stored transforms when it is verified again.
        func setMarkersShown(_ shown: Bool) {
            guard markerAnchor.isEnabled != shown else { return }
            markerAnchor.isEnabled = shown
            if shown { renderedRevision = -1 }
        }

        func syncMarkers() {
            if renderedRevision != model.markerRevision {
                renderedRevision = model.markerRevision
                rebuildMarkers()
            }
            let preview = PreviewState(points: previewPoints())
            if preview != renderedPreview {
                renderedPreview = preview
                rebuildPreview(preview)
            }
        }

        /// Every saved annotation gets a marker from the shared factory (Task 11), placed with
        /// its stored transform exactly.
        private func rebuildMarkers() {
            for child in markerAnchor.children.map({ $0 }) where child !== previewRoot {
                child.removeFromParent()
            }
            let annotations = model.annotations
            for sampler in annotations.samplers { markerAnchor.addChild(AnnotationMarkerFactory.samplerMarker(for: sampler)) }
            for hvac in annotations.hvac { markerAnchor.addChild(AnnotationMarkerFactory.hvacMarker(for: hvac)) }
            for measurement in annotations.measurements { markerAnchor.addChild(AnnotationMarkerFactory.measurementMarker(for: measurement)) }
            for point in annotations.referencePoints { markerAnchor.addChild(AnnotationMarkerFactory.referencePointMarker(for: point)) }
            lastLabelUpdate = 0
        }

        #if DEBUG
        private func screenPoint(forImagePoint point: CGPoint) -> CGPoint? {
            guard let arView, let frame = arView.session.currentFrame, let orientation = arView.window?.windowScene?.interfaceOrientation else { return nil }
            let normalized = point.applying(frame.displayTransform(for: orientation, viewportSize: arView.bounds.size))
            return CGPoint(x: normalized.x * arView.bounds.width, y: normalized.y * arView.bounds.height)
        }

        private func markerWorldTransforms() -> [UUID: simd_float4x4] {
            var transforms: [UUID: simd_float4x4] = [:]
            for marker in markerAnchor.children {
                if let id = UUID(uuidString: marker.name) { transforms[id] = marker.transformMatrix(relativeTo: nil) }
            }
            return transforms
        }
        #endif

        private func previewPoints() -> [SIMD3<Float>] {
            switch model.mode {
            case .measuring:
                switch model.measurement.stage {
                case .noPoints: return []
                case .pointA(let a): return [a]
                case .bothPoints(let a, let b): return [a, b]
                }
            case .measuringVentSize(let corners):
                return ([model.pendingHVAC?.placement.transform.position] + corners.points).compactMap { $0 }
            case .idle, .placingSampler, .placingHVAC, .placingReferencePoint, .moving:
                let ventCenter = model.pendingHVAC.map { $0.rectangle?.center ?? $0.placement.transform.position }
                let pending = [model.pendingSampler?.hit.position, ventCenter, model.pendingReferencePoint?.hit.position]
                return model.sheet == nil ? [] : pending.compactMap { $0 }
            }
        }

        private func rebuildPreview(_ preview: PreviewState) {
            previewRoot.children.removeAll()
            let material = RenderStyle.unlit(RenderStyle.measurement)
            for point in preview.points {
                let dot = ModelEntity(mesh: .generateSphere(radius: 0.015), materials: [material])
                dot.position = point
                previewRoot.addChild(dot)
            }
            if case .measuring = model.mode, preview.points.count == 2,
               let line = RenderStyle.tube(from: preview.points[0], to: preview.points[1], mesh: .generateCylinder(height: 1, radius: 0.004), material: material) {
                previewRoot.addChild(line)
            }
        }

        @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let arView, recognizer.state == .ended else { return }
            selectMarker(at: recognizer.location(in: arView))
        }

        private func selectMarker(at point: CGPoint) {
            guard let arView else { return }
            var entity = arView.entity(at: point)
            while let current = entity {
                if let id = UUID(uuidString: current.name) {
                    model.select(annotationID: id)
                    return
                }
                entity = current.parent
            }
            model.select(annotationID: nil)
        }

        /// Keeps the interface orientation for photos current, and grows labels a little with
        /// distance so sampler IDs stay readable across a room (`LiveMarkerLabelScale`).
        private func sceneDidUpdate() {
            guard let arView else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastLabelUpdate > 0.2 else { return }
            lastLabelUpdate = now
            if let orientation = arView.window?.windowScene?.interfaceOrientation, model.interfaceOrientation != orientation {
                model.interfaceOrientation = orientation
            }
            guard let fov = verticalFieldOfView(of: arView) else { return }
            let camera = arView.cameraTransform.translation
            let viewportHeight = Float(arView.bounds.height)
            for marker in markerAnchor.children where marker !== previewRoot {
                for label in labels(in: marker) {
                    let distance = simd_distance(label.position(relativeTo: nil), camera)
                    let scale = LiveMarkerLabelScale.scale(distanceMeters: distance, viewportHeightPoints: viewportHeight, verticalFOVRadians: fov)
                    label.scale = SIMD3<Float>(repeating: scale)
                }
            }
        }

        private func labels(in entity: Entity) -> [Entity] {
            var found: [Entity] = entity.name == AnnotationMarkerFactory.labelName ? [entity] : []
            for child in entity.children {
                found += labels(in: child)
            }
            return found
        }

        /// From the projection matrix of the newest frame for this view. The frame is used only here.
        private func verticalFieldOfView(of arView: ARView) -> Float? {
            guard let frame = arView.session.currentFrame, let orientation = arView.window?.windowScene?.interfaceOrientation,
                  arView.bounds.width > 0, arView.bounds.height > 0 else { return nil }
            let projection = frame.camera.projectionMatrix(for: orientation, viewportSize: arView.bounds.size, zNear: 0.01, zFar: 100)
            let yScale = projection.columns.1.y
            guard yScale.isFinite, yScale > 0 else { return nil }
            return 2 * atan(1 / yScale)
        }
    }
}
