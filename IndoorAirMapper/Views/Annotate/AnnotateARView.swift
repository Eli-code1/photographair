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
    /// Task b91: the good spots for the CO2 sensor are drawn once they are made, only while it is placed.
    var showsSensorZones = false
    /// Task 120 (audit S8): the tapped corners while the room is lined up (`AnnotateModel.cornerTapMarks`).
    var cornerMarks: [SIMD3<Float>] = []

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> CameraPictureContainer {
        // The view belongs to the room, not to this screen: the session manager makes it once
        // and keeps it, because the session stops when its last camera view is released.
        // Everything that is added to it here is removed in `detach()`. The container is of
        // this screen: under the view it has the place for the app's own picture.
        AppLog.step("annotation screen opened")
        let arView = model.sessionManager.cameraViewForAnnotation()
        let container = CameraPictureContainer(arView: arView)
        context.coordinator.attach(to: arView, in: container)
        AppLog.record("annotate", "camera view made \(model.sessionManager.sessionDescription)")
        return container
    }

    func updateUIView(_ container: CameraPictureContainer, context: Context) {
        context.coordinator.model = model
        context.coordinator.setMarkersShown(showsMarkers)
        context.coordinator.syncMarkers()
        context.coordinator.syncSensorZones(shown: showsSensorZones)
        context.coordinator.syncCornerMarks(cornerMarks)
    }

    static func dismantleUIView(_ container: CameraPictureContainer, coordinator: Coordinator) {
        AppLog.record("annotate", "camera view removed \(coordinator.model.sessionManager.sessionDescription)")
        // SwiftUI may make the next screen before it removes this one. The kept view is then in
        // the next screen's container already, and what is set on it now is the next screen's:
        // its background is not restored and the view is not emptied (review A, M11).
        let isStillHere = container.arView.superview === container
        coordinator.detach(restoringTheView: isStillHere)
        if isStillHere {
            coordinator.model.sessionManager.cameraViewWasClosed(container.arView)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var model: AnnotateModel
        private weak var arView: ARView?
        private weak var container: CameraPictureContainer?
        /// Draws the camera picture itself when RealityKit's is black.
        let pictureSwitch = OwnCameraPictureSwitch()
        /// World-anchored at the identity, so a marker's transform is its stored world transform.
        private let markerAnchor = AnchorEntity(world: matrix_identity_float4x4)
        /// Points and lines of a placement that is not saved yet.
        private let previewRoot = Entity()
        /// Task b91: the good spots for the CO2 sensor on furniture tops. Under the marker anchor, so they hide with
        /// the markers while the position isn't confirmed (rule 11).
        private var sensorZoneRoot: Entity?
        private var renderedSensorZones: MonitorPlacementZones?
        /// Task b96: when the spots' dashed outlines were drawn, so their dashes move on from there.
        private var sensorOutlinesDrawnAt: TimeInterval = 0
        private var lastZoneFadeAt: TimeInterval?
        /// Task 104, the guide's first version: the chevrons, the pin, the ring and the see-through sensor, under the
        /// marker anchor.
        private let co2GuideRenderer = CO2GuideRenderer()
        /// Task 120 (audit S8): the rings at the tapped corners.
        private let cornerMarkDrawing = CornerTapMarkDrawing()
        private var lastCO2GuideLook: TimeInterval = -.infinity
        private var renderedRevision = -1
        private var renderedPreview: PreviewState?
        private var updateSubscription: (any Cancellable)?
        private var lastLabelUpdate: TimeInterval = 0
        /// Watches whether the view really shows the camera, for the flight recorder.
        private var livenessTask: Task<Void, Never>?
        /// Task 137: quicker readings of the picture while it is still black, for the spinner only.
        private var loadingTask: Task<Void, Never>?
        private var loadingGeneration = 0
        private var renderedUpdates = 0
        /// Whether the picture of the view is black (`CameraPictureWatch` in the package).
        private var pictureWatch = CameraPictureWatch()
        private var tapRecognizer: UITapGestureRecognizer?
        /// The picture is judged again when the app is active again (review A, M6).
        private var activeObserver: (any NSObjectProtocol)?
        private lazy var handTurn = AnnotateHandTurn { [unowned self] in self.model }
        #if DEBUG
        /// For the device self test: how bright the picture was when it was last read.
        static var debugLastBrightness: Double?
        /// For the device self test: what the user saw at that reading while the app drew its
        /// own picture (a snapshot of the window region), nil while RealityKit's is shown.
        static var debugLastSeenBrightness: Double?
        /// For the device self test: the camera view on screen.
        static weak var debugCurrent: Coordinator?
        var debugArView: ARView? { arView }
        var debugContainer: CameraPictureContainer? { container }
        var debugPictureVerdict: CameraPictureWatch.Verdict { pictureWatch.verdict }
        /// For the self test `ownPicture`: shows `source` now, whatever the watch says.
        func debugShow(_ source: OwnCameraPicture.Source) {
            guard let arView, let container else { return }
            if pictureSwitch.show(source, arView: arView, container: container) {
                AppLog.record("annotate", "camera picture \(pictureSwitch.recordName), asked by the self test")
            }
        }
        #endif

        /// What the preview shows. Compared, so it is rebuilt only when it changes.
        private struct PreviewState: Equatable {
            var points: [SIMD3<Float>]
        }

        init(model: AnnotateModel) {
            self.model = model
        }

        func attach(to arView: ARView, in container: CameraPictureContainer) {
            self.arView = arView
            self.container = container
            #if DEBUG
            Self.debugCurrent = self
            #endif
            markerAnchor.addChild(previewRoot)
            arView.scene.addAnchor(markerAnchor)
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            arView.addGestureRecognizer(recognizer)
            tapRecognizer = recognizer
            handTurn.attach(to: arView)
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
            // A view that was black at an earlier opening is black again: its picture is drawn
            // by the app from the start.
            pictureWatch = CameraPictureWatch(knownBlack: model.sessionManager.cameraViewIsKnownBlack(arView))
            showPictureTheWatchAsksFor()
            model.cameraPictureLoading.opened()
            startLoadingReadings()
            startLivenessRecording()
            watchAgainWhenActive()
        }

        /// Task 137: until the picture has shown once, it is read every 0.2 s for the first 3 s and every 0.5 s after
        /// (`CameraPictureLoading.nextReading`), so the spinner goes soon after the picture comes. Only RealityKit's
        /// picture is read, and only while frames arrive (review 1: each reading is a full snapshot, and with the
        /// camera off nothing can change); the own picture says it drew a frame itself. Nothing is recorded: the
        /// watch's ticks do that. Ends once the picture has shown.
        private func startLoadingReadings() {
            guard loadingTask == nil else { return }
            loadingGeneration += 1
            let generation = loadingGeneration
            loadingTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let next = self.flatMap({ $0.model.cameraPictureLoading.nextReading(cameraIsLive: $0.model.sessionManager.isCameraLive) }) else { break }
                    try? await Task.sleep(for: .seconds(next.afterSeconds))
                    guard let self, !Task.isCancelled, let arView = self.arView else { break }
                    let sign = self.model.cameraPictureLoading
                    let manager = self.model.sessionManager
                    if next.readsPicture, manager.isCameraLive, !self.pictureSwitch.isDrawing {
                        let brightness = CameraPictureReading.mean(await CameraPictureReading.snapshotGrid(of: arView))
                        guard !Task.isCancelled else { break }
                        sign.readView(brightness: brightness, cameraIsLive: manager.isCameraLive)
                    } else {
                        sign.update()
                    }
                }
                // Review 1, Minor 5: only this loop's own handle, never a newer loop's.
                if let self, self.loadingGeneration == generation { self.loadingTask = nil }
            }
        }

        /// A picture that was fine can turn black later in the same opening, after the iPad was
        /// locked: the watch judges again, with the ticks of one a second of a new opening.
        private func watchAgainWhenActive() {
            activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.arView != nil else { return }
                    self.pictureWatch.watchAgain()
                    self.livenessTask?.cancel()
                    self.startLivenessRecording()
                }
            }
        }

        private func showPictureTheWatchAsksFor() {
            guard let arView, let container else { return }
            let manager = model.sessionManager
            let source = OwnCameraPicture.source(
                verdict: pictureWatch.verdict, way: manager.ownPictureWay, always: manager.drawsOwnPictureAlways
            )
            if pictureSwitch.show(source, arView: arView, container: container) {
                AppLog.record("annotate", "camera picture \(pictureSwitch.recordName) verdict=\(pictureWatch.verdict.rawValue) \(manager.sessionDescription)")
            }
        }

        /// Records how many times the view was drawn, how old the newest camera frame is, and how
        /// bright the picture on screen is. A black screen shows as brightness near 0. The ticks
        /// come as often as the watch asks (`CameraPictureWatch.secondsToNextTick`): every second
        /// until it has a verdict.
        private func startLivenessRecording() {
            livenessTask = Task { [weak self] in
                var tick = 0
                while !Task.isCancelled {
                    let pause = self?.pictureWatch.secondsToNextTick ?? CameraPictureWatch.secondsWhileWatching
                    try? await Task.sleep(for: .seconds(pause))
                    guard let self, !Task.isCancelled, let arView = self.arView else { return }
                    tick += 1
                    let updates = self.renderedUpdates
                    self.renderedUpdates = 0
                    let brightness = CameraPictureReading.mean(await CameraPictureReading.snapshotGrid(of: arView))
                    #if DEBUG
                    Self.debugLastBrightness = brightness
                    #endif
                    let window = arView.window != nil
                    let size = "\(Int(arView.bounds.width))x\(Int(arView.bounds.height))"
                    let text = brightness.map { String(format: "%.3f", $0) } ?? "no picture"
                    let manager = self.model.sessionManager
                    // Only while the app draws the picture: what the user sees is then not in the
                    // snapshot of the view, and a snapshot of the window costs more.
                    let seenBrightness = self.pictureSwitch.isDrawing
                        ? CameraPictureReading.mean(CameraPictureReading.screenGrid(of: arView)) : nil
                    #if DEBUG
                    Self.debugLastSeenBrightness = seenBrightness
                    #endif
                    let seen = self.pictureSwitch.isDrawing
                        ? " seen=" + (seenBrightness.map { String(format: "%.3f", $0) } ?? "none")
                            + " ownDrawn=\(self.pictureSwitch.takeDrawnFrames())"
                        : ""
                    AppLog.record(
                        "annotate",
                        "camera view tick=\(tick) drawn=\(updates) brightness=\(text) picture=\(self.pictureSwitch.recordName)\(seen) "
                            + "inWindow=\(window) size=\(size) sameSession=\(arView.session === manager.session) \(manager.sessionDescription)"
                    )
                    // Task 137: the spinner reads the same picture the user sees.
                    let sign = self.model.cameraPictureLoading
                    if self.pictureSwitch.isDrawing {
                        sign.readSeen(brightness: seenBrightness, cameraIsLive: manager.isCameraLive)
                    } else {
                        sign.readView(brightness: brightness, cameraIsLive: manager.isCameraLive)
                    }
                    // While the app draws its own picture over a fine one (-ownPictureAlways, or the
                    // self test ownPicture forcing it), the snapshot of the view does not show
                    // RealityKit's picture, so it must not challenge the fine verdict.
                    let judges = !(self.pictureSwitch.isDrawing && self.pictureWatch.verdict == .fine)
                    let newVerdict = judges
                        ? self.pictureWatch.observe(brightness: brightness, cameraIsLive: manager.isCameraLive) : nil
                    if newVerdict == .fine, self.pictureWatch.isFoundFineAgain {
                        AppLog.record(
                            "annotate",
                            "CAMERA VIEW FINE AGAIN: tick=\(tick) brightness=\(text) picture=\(self.pictureSwitch.recordName) "
                                + "\(manager.sessionDescription)"
                        )
                    }
                    if newVerdict == .black {
                        AppLog.record(
                            "annotate",
                            "CAMERA VIEW BLACK: \(CameraPictureWatch.ticksToJudge) ticks under "
                                + String(format: "%.3f", CameraPictureWatch.blackBelow)
                                + " while frames arrive, viewsMade=\(manager.cameraViewsMade) keptView=\(manager.keepsCameraView(arView)) "
                                + "\(manager.lifeRecorder.facts) \(manager.sessionDescription)"
                        )
                        manager.cameraViewWasFoundBlack(arView)
                        self.showPictureTheWatchAsksFor()
                        // Says whether the own picture now replaces the black one (it does not
                        // when a debug build switched it off with -ownPictureWay none).
                        AppLog.record(
                            "annotate",
                            (self.pictureSwitch.isDrawing ? "OWN CAMERA PICTURE DRAWN: " : "OWN CAMERA PICTURE NOT DRAWN: ")
                                + "tick=\(tick) brightness=\(text) picture=\(self.pictureSwitch.recordName)"
                        )
                    }
                }
            }
        }

        func detach(restoringTheView: Bool = true) {
            if restoringTheView { pictureSwitch.remove() }
            livenessTask?.cancel()
            livenessTask = nil
            loadingTask?.cancel()
            loadingTask = nil
            // The view is the next screen's already when it isn't restored, and so is the spinner's answer.
            if restoringTheView { model.cameraPictureLoading.closed() }
            if let activeObserver {
                NotificationCenter.default.removeObserver(activeObserver)
            }
            activeObserver = nil
            updateSubscription?.cancel()
            updateSubscription = nil
            arView?.scene.removeAnchor(markerAnchor)
            sensorZoneRoot?.removeFromParent()
            sensorZoneRoot = nil
            renderedSensorZones = nil
            co2GuideRenderer.remove()
            cornerMarkDrawing.remove()
            // The view is the next screen's already when it isn't restored: what it set stays. Review m5: the markers
            // are not drawn again onto the anchor just taken off the view.
            if restoringTheView { setOcclusion(false, redrawingMarkers: false) }
            // The view lives on after this screen, so nothing of this screen stays on it.
            if let tapRecognizer {
                arView?.removeGestureRecognizer(tapRecognizer)
            }
            tapRecognizer = nil
            handTurn.detach()
        }

        /// Task 120 (audit S8).
        func syncCornerMarks(_ marks: [SIMD3<Float>]) {
            cornerMarkDrawing.show(marks, in: arView)
        }

        /// Hides every marker and preview while the frame is not verified, and rebuilds them from
        /// the stored transforms when it is verified again.
        func setMarkersShown(_ shown: Bool) {
            guard markerAnchor.isEnabled != shown else { return }
            markerAnchor.isEnabled = shown
            if shown { renderedRevision = -1 }
        }

        func syncMarkers() {
            // Task 80: the true floor. When a position check found the floor higher or lower
            // than at the scan, everything drawn is shifted by that for the visit
            // (`TrueFloorShift`). The stored positions stay in the frame of the scan.
            let shift = Float(model.sessionManager.trueFloorShiftMeters)
            if markerAnchor.position.y != shift {
                markerAnchor.position = SIMD3<Float>(0, shift, 0)
            }
            // Audit ANNO-2: the aimed point is in the scan's numbers now (`RaycastService`), as the spots are, so the
            // spots are drawn with the markers' shift and the verdict and the drawn green still agree at the aim.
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
            for child in markerAnchor.children.map({ $0 }) where child !== previewRoot && child !== sensorZoneRoot && child.name != CO2GuideRenderer.rootName {
                child.removeFromParent()
            }
            let annotations = model.annotations
            // Task 119 (audit m6): while the CO2 sensor is placed (occlusion is on only then) the samplers and vents are
            // drawn faint, so they don't compete with the green and the arrows; the vents still show what the green
            // keeps away from.
            let faintWhilePlacing: Float? = isOcclusionOn ? 0.35 : nil
            for sampler in annotations.samplers {
                let marker = AnnotationMarkerFactory.samplerMarker(for: sampler, showsFacingArrow: true)
                if let faintWhilePlacing { marker.components.set(OpacityComponent(opacity: faintWhilePlacing)) }
                markerAnchor.addChild(marker)
            }
            // Task 104: turned with the room model, as Review in 3D draws them, at their saved place (review S7), and
            // over real things while they hide what they cover, as the labels are.
            let overRealThings = isOcclusionOn
            let ventRoom = VentPlateDrawing.Room(geometry: model.roomGeometry)
            for hvac in annotations.hvac {
                let marker = AnnotationMarkerFactory.hvacMarker(for: hvac, room: ventRoom, drawnOverRealThings: overRealThings, inTheCamera: true)
                if let faintWhilePlacing { marker.components.set(OpacityComponent(opacity: faintWhilePlacing)) }
                markerAnchor.addChild(marker)
            }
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
            case .idle, .choosingSamplerType, .placingSampler, .placingHVAC, .moving, .findingOutline, .reviewingOutline, .placingCO2Sensor:
                let ventCenter = model.pendingHVAC.map { $0.rectangle?.center ?? $0.placement.transform.position }
                let pending = [model.pendingSampler?.hit.position, ventCenter]
                return model.sheet == nil ? [] : pending.compactMap { $0 }
            }
        }

        /// Task b91: built once per placing visit, taken away when placing ends. The green itself never changes with
        /// the aim (task 104's guide moves its see-through sensor with it).
        func syncSensorZones(shown: Bool) {
            let zones = shown ? model.sensorZones : nil
            // Review m3 of task 108: a live top found or moved remakes only its own fill and outline.
            if let zones, let rendered = renderedSensorZones, zones != rendered, let root = sensorZoneRoot {
                renderedSensorZones = zones
                let made = SensorZoneRenderer.update(root, from: rendered, to: zones, reduceTransparency: UIAccessibility.isReduceTransparencyEnabled)
                AppLog.record("annotate", "sensor spots redrawn made=\(made) planes=\(root.children.filter { $0.name.hasPrefix(SensorZoneRenderer.spotPrefix) }.count)")
                return
            }
            if zones != renderedSensorZones {
                renderedSensorZones = zones
                sensorZoneRoot?.removeFromParent()
                sensorZoneRoot = nil
                if zones == nil { co2GuideRenderer.remove() }
                if let zones {
                    // Task 119 (audit S8, m3): faded in, and stronger with Reduce Transparency.
                    let root = SensorZoneRenderer.root(for: zones, reduceTransparency: UIAccessibility.isReduceTransparencyEnabled, fadesIn: true)
                    markerAnchor.addChild(root)
                    sensorZoneRoot = root
                    sensorOutlinesDrawnAt = ProcessInfo.processInfo.systemUptime
                    AppLog.record("annotate", "sensor spots drawn planes=\(root.children.filter { $0.name.hasPrefix(SensorZoneRenderer.spotPrefix) }.count) outlines=\(root.children.filter { $0.name.hasPrefix(SensorZoneRenderer.outlinePrefix) }.count) patches=\(zones.spots.patches.count) fallback=\(zones.spots.fallback != nil)")
                }
                setOcclusion(sensorZoneRoot != nil)
            }
        }

        /// Fix round 2 of task b89: real surfaces in front of a spot hide it. On only while the spots are drawn,
        /// so only while the CO2 sensor is placed; off when they go and when the screen closes. A setting of the
        /// view: the annotation configuration already builds the room's mesh (LiDAR), so the session isn't run
        /// again or paused (rule 2). The markers of vents and samplers are hidden behind real surfaces too while
        /// it is on.
        private func setOcclusion(_ on: Bool, redrawingMarkers: Bool = true) {
            guard let arView, ARSessionManager.isLiDARSupported,
                  arView.environment.sceneUnderstanding.options.contains(.occlusion) != on else { return }
            if on {
                arView.environment.sceneUnderstanding.options.insert(.occlusion)
            } else {
                arView.environment.sceneUnderstanding.options.remove(.occlusion)
            }
            AppLog.record("annotate", "sensor zones occlusion \(on ? "on" : "off")")
            // Task 104: the vents are drawn again, over real things or not.
            guard redrawingMarkers else { return }
            if markerAnchor.isEnabled {
                renderedRevision = model.markerRevision
                rebuildMarkers()
            } else {
                renderedRevision = -1
            }
        }

        /// Task 104: real surfaces hide what is behind them in the camera now.
        private var isOcclusionOn: Bool {
            arView?.environment.sceneUnderstanding.options.contains(.occlusion) ?? false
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
            // Task 110: while the room is lined up by two corners, a tap is a corner.
            if model.cornerLineUp?.phase.takesATap == true {
                let orientation = arView.window?.windowScene?.interfaceOrientation ?? .landscapeRight
                model.tapCorner(viewPoint: recognizer.location(in: arView), viewportSize: arView.bounds.size, orientation: orientation)
                return
            }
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
            if pictureSwitch.isDrawing, let arView, let frame = model.sessionManager.currentFrameWhileRunning,
               let orientation = arView.window?.windowScene?.interfaceOrientation {
                let drawnBefore = pictureSwitch.lastDrawnFrameTime
                pictureSwitch.draw(frame, orientation: orientation, viewSize: arView.bounds.size)
                // Task 137: a new frame of the camera, not the last one drawn again.
                if pictureSwitch.lastDrawnFrameTime != drawnBefore { model.cameraPictureLoading.ownPictureDrew() }
            }
            // Outlines follow the vent as the iPad moves, so their camera is set every frame,
            // but only while something drawn follows it: each new camera redraws what reads it
            // (review A, I1).
            if let arView, model.needsViewCamera {
                updateViewCamera(of: arView)
            }
            // Task b96: the dashes around the green move slowly along its edge, only the texture's offset, every
            // frame while the spots are drawn. Still when the iPad asks for less motion.
            if let sensorZoneRoot, !UIAccessibility.isReduceMotionEnabled {
                SensorZoneRenderer.moveOutlines(in: sensorZoneRoot, seconds: ProcessInfo.processInfo.systemUptime - sensorOutlinesDrawnAt)
            }
            // Task 119 (audit S8): new green fades in and old green out.
            if let sensorZoneRoot {
                let now = ProcessInfo.processInfo.systemUptime
                SensorZoneRenderer.fade(in: sensorZoneRoot, elapsed: min(max(now - (lastZoneFadeAt ?? now), 0), 0.25))
                lastZoneFadeAt = now
            }
            updateCO2Guide()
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
            for marker in markerAnchor.children where marker !== previewRoot && marker !== sensorZoneRoot && marker.name != CO2GuideRenderer.rootName {
                for label in labels(in: marker) {
                    let distance = simd_distance(label.position(relativeTo: nil), camera)
                    let scale = LiveMarkerLabelScale.scale(distanceMeters: distance, viewportHeightPoints: viewportHeight, verticalFOVRadians: fov)
                    label.scale = SIMD3<Float>(repeating: scale)
                }
            }
        }

        /// Task 104: the guide looks at most 15 times a second (`CO2GuideConstants.ghostLooksPerSecond`) and is drawn
        /// every frame, only while the sensor is placed, its spots are drawn and the iPad's place is confirmed. The
        /// camera is handed over in the scan's numbers: the true floor shift taken off, as the aim is.
        private func updateCO2Guide() {
            guard let arView, sensorZoneRoot != nil, model.mode == .placingCO2Sensor, let guide = model.co2Guide else { return }
            let now = ProcessInfo.processInfo.systemUptime
            // Task 119: the recorder says the strip is hidden while the iPad's place isn't confirmed.
            guard markerAnchor.isEnabled else {
                co2GuideRenderer.noteHidden(guide, now: now)
                return
            }
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            if now - lastCO2GuideLook >= 1 / CO2GuideConstants.ghostLooksPerSecond, let fov = verticalFieldOfView(of: arView) {
                lastCO2GuideLook = now
                var matrix = arView.cameraTransform.matrix
                matrix.columns.3.y -= Float(model.sessionManager.trueFloorShiftMeters)
                let camera = ViewCamera(cameraToWorld: matrix, verticalFOVRadians: fov,
                                        viewportSize: SIMD2(Float(arView.bounds.width), Float(arView.bounds.height)))
                model.updateCO2Guide(camera: camera, now: now, reduceMotion: reduceMotion,
                                     imagePoint: { [weak self] point in self?.imagePoint(ofScanPoint: point) })
            }
            co2GuideRenderer.sync(guide, under: markerAnchor, now: now, reduceMotion: reduceMotion,
                                  reduceTransparency: UIAccessibility.isReduceTransparencyEnabled)
        }

        /// Task 108: where a point in the scan's numbers lies in the camera image (normalized, as the Place button's
        /// raycast takes it), so a ray from the camera can read the real top under the green. Nil while the point is
        /// behind the iPad or off the screen. The frame is read through the session manager and used only here.
        private func imagePoint(ofScanPoint point: SIMD3<Float>) -> CGPoint? {
            guard let arView, let frame = model.sessionManager.currentFrameWhileRunning,
                  let orientation = arView.window?.windowScene?.interfaceOrientation,
                  arView.bounds.width > 0, arView.bounds.height > 0 else { return nil }
            var world = point
            world.y += Float(model.sessionManager.trueFloorShiftMeters)
            let camera = arView.cameraTransform.matrix
            let forward = -SIMD3<Float>(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
            let position = SIMD3<Float>(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
            guard simd_dot(world - position, forward) > 0.1, let viewPoint = arView.project(world) else { return nil }
            let size = arView.bounds.size
            // A margin, so a ray at the very edge of the picture isn't taken.
            guard viewPoint.x >= size.width * 0.05, viewPoint.x <= size.width * 0.95,
                  viewPoint.y >= size.height * 0.05, viewPoint.y <= size.height * 0.95 else { return nil }
            let normalized = CGPoint(x: viewPoint.x / size.width, y: viewPoint.y / size.height)
            return normalized.applying(frame.displayTransform(for: orientation, viewportSize: size).inverted())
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
