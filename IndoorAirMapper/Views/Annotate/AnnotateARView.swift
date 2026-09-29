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
        // The view belongs to the room, not to this screen: the session manager makes it once
        // and keeps it, because the session stops when its last camera view is released.
        // Everything that is added to it here is removed in `detach()`.
        let arView = model.sessionManager.cameraViewForAnnotation()
        context.coordinator.attach(to: arView)
        AppLog.record("annotate", "camera view made \(model.sessionManager.sessionDescription)")
        return arView
    }

    func updateUIView(_ arView: ARView, context: Context) {
        context.coordinator.model = model
        context.coordinator.setMarkersShown(showsMarkers)
        context.coordinator.syncMarkers()
    }

    static func dismantleUIView(_ arView: ARView, coordinator: Coordinator) {
        AppLog.record("annotate", "camera view removed \(coordinator.model.sessionManager.sessionDescription)")
        coordinator.detach()
        coordinator.model.sessionManager.cameraViewWasClosed(arView)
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
        /// Watches whether the view really shows the camera, for the flight recorder.
        private var livenessTask: Task<Void, Never>?
        private var renderedUpdates = 0
        /// Whether the picture of the view is black (`CameraPictureWatch` in the package).
        private var pictureWatch = CameraPictureWatch()
        private var tapRecognizer: UITapGestureRecognizer?
        #if DEBUG
        /// For the device self test: how bright the picture was when it was last read.
        static var debugLastBrightness: Double?
        #endif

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
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            arView.addGestureRecognizer(recognizer)
            tapRecognizer = recognizer
            #if DEBUG
            model.debugHooks = AnnotateModel.DebugHooks(
                markerWorldTransforms: { [weak self] in self?.markerWorldTransforms() ?? [:] },
                screenPoint: { [weak self] in self?.arView?.project($0) },
                screenPointForImagePoint: { [weak self] in self?.screenPoint(forImagePoint: $0) },
                tap: { [weak self] in self?.selectMarker(at: $0) }
            )
            #endif
            updateSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.renderedUpdates += 1
                    self?.sceneDidUpdate()
                }
            }
            syncMarkers()
            startLivenessRecording()
        }

        /// Records once a second for the first seconds, then every ten seconds: how many times
        /// the view was drawn, how old the newest camera frame is, and how bright the picture
        /// on screen is. A black screen shows as brightness near 0.
        private func startLivenessRecording() {
            livenessTask = Task { [weak self] in
                var tick = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(tick < 8 ? 1 : 10))
                    guard let self, !Task.isCancelled, let arView = self.arView else { return }
                    tick += 1
                    let updates = self.renderedUpdates
                    self.renderedUpdates = 0
                    let brightness = await Self.brightness(of: arView)
                    #if DEBUG
                    Self.debugLastBrightness = brightness
                    #endif
                    let window = arView.window != nil
                    let size = "\(Int(arView.bounds.width))x\(Int(arView.bounds.height))"
                    let text = brightness.map { String(format: "%.3f", $0) } ?? "no picture"
                    let manager = self.model.sessionManager
                    AppLog.record(
                        "annotate",
                        "camera view tick=\(tick) drawn=\(updates) brightness=\(text) inWindow=\(window) size=\(size) "
                            + "sameSession=\(arView.session === manager.session) \(manager.sessionDescription)"
                    )
                    if self.pictureWatch.observe(brightness: brightness, cameraIsLive: manager.isCameraLive) == .black {
                        AppLog.record(
                            "annotate",
                            "CAMERA VIEW BLACK: \(CameraPictureWatch.ticksToJudge) ticks under "
                                + String(format: "%.3f", CameraPictureWatch.blackBelow)
                                + " while frames arrive, viewsMade=\(manager.cameraViewsMade) keptView=\(manager.keepsCameraView(arView)) "
                                + "\(manager.lifeRecorder.facts) \(manager.sessionDescription)"
                        )
                    }
                }
            }
        }

        /// Mean brightness of what the view shows, 0 (black) to 1 (white).
        private static func brightness(of arView: ARView) async -> Double? {
            let image: UIImage? = await withCheckedContinuation { continuation in
                arView.snapshot(saveToHDR: false) { continuation.resume(returning: $0) }
            }
            guard let cgImage = image?.cgImage else { return nil }
            let side = 16
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            guard let context = CGContext(
                data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            var sum = 0.0
            for index in stride(from: 0, to: pixels.count, by: 4) {
                sum += (Double(pixels[index]) + Double(pixels[index + 1]) + Double(pixels[index + 2])) / 3
            }
            return sum / Double(side * side) / 255
        }

        func detach() {
            livenessTask?.cancel()
            livenessTask = nil
            updateSubscription?.cancel()
            updateSubscription = nil
            arView?.scene.removeAnchor(markerAnchor)
            // The view lives on after this screen, so nothing of this screen stays on it.
            if let tapRecognizer {
                arView?.removeGestureRecognizer(tapRecognizer)
            }
            tapRecognizer = nil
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
            for sampler in annotations.samplers { markerAnchor.addChild(AnnotationMarkerFactory.samplerMarker(for: sampler, showsFacingArrow: true)) }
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
            case .idle, .placingSampler, .placingHVAC, .placingReferencePoint, .moving, .findingOutline, .reviewingOutline:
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
            // Outlines follow the vent as the iPad moves, so their camera is set every frame.
            if let arView, model.mode == .reviewingOutline || model.mode == .findingOutline || model.showsHighlights {
                updateViewCamera(of: arView)
            }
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

        private func updateViewCamera(of arView: ARView) {
            guard let fov = verticalFieldOfView(of: arView) else { return }
            let camera = ViewCamera(
                cameraToWorld: arView.cameraTransform.matrix,
                verticalFOVRadians: fov,
                viewportSize: SIMD2(Float(arView.bounds.width), Float(arView.bounds.height))
            )
            if model.viewCamera != camera { model.viewCamera = camera }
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
