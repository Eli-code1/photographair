import Foundation
import Observation
import simd
import IndoorAirMapperCore

enum ReviewSegment: String, CaseIterable, Identifiable {
    case room = "Room", samplers = "Samplers", hvac = "Vents", airflow = "Airflow"
    var id: String { rawValue }
}

enum ReviewSelection: Equatable {
    case sampler(UUID)
    case hvac(UUID)
}

enum ReviewAirflowStatus: Equatable {
    case off, computing, shown, failed
}

/// State and actions for one room's 3D review. Views only display this and forward taps; all edits
/// go through `AnnotationEditor` (spec §94), all formatting through the package helpers.
@MainActor @Observable final class RoomReviewModel {
    let projectID: UUID
    let roomID: UUID
    private let store: any ProjectStoring
    private let estimator: any AirflowEstimating
    /// Internal, not private, for placing on the room model (RoomReviewModel+Placement.swift).
    let editor: AnnotationEditor

    private(set) var room: RoomRecord?
    private(set) var geometry: RoomGeometry?
    /// Furniture designs for the geometry's objects, computed off the main actor at load.
    private(set) var furnitureModels: [UUID: FurnitureModel] = [:]
    /// Task b85: the tops of that furniture as drawn, built with the models, so a tap or a drag
    /// frame lands on a mattress or a seat without building any model.
    private(set) var drawnTops = DrawnFurnitureTops()
    private(set) var annotations: RoomAnnotations
    /// Where this room's CO2 sensors were placed with the camera. Read-only here, and kept apart
    /// from the annotations, so they never count as a sampler or a vent.
    private(set) var co2SensorSpots: [CO2SensorSpot] = []
    private(set) var airflowDocument: AirflowDocument
    private(set) var airflowStatus: ReviewAirflowStatus = .off
    private(set) var isLoaded = false
    /// Bumped whenever the scene content changes, so the 3D view rebuilds only when it must.
    private(set) var sceneRevision = 0

    var flags: FeatureFlags
    private(set) var camera = ReviewCameraFraming.defaultCamera
    var visibility = ReviewLayerVisibility()
    /// Audit REV-9: a sampler or vent selected (a tap, or the one just saved) closes a door's or window's panel, in the
    /// model, so the panel can't come back in front of the new inspector.
    var selection: ReviewSelection? {
        didSet { if selection != nil { openingsState.selectedSurfaceID = nil } }
    }
    var errorMessage: String?
    /// Task 133, review 2: how this screen read the room's scan-alignment.json when it opened.
    private(set) var alignmentReading: ScanAlignmentReading = .missing
    /// Why nothing can be placed on the model here, nil when it can: a scan-alignment.json that can't be read, so the
    /// frame of a placement isn't known (`HandPlacedFrameError`). The camera screen says the same for this room.
    var placingRefusal: String? { alignmentReading == .unreadable ? HandPlacedFrameError.alignmentUnreadable.text : nil }
    /// Task b106: the alert says what failed (`AlertTitles`), never "Something Went Wrong". Every error here is a
    /// change that wasn't saved, except the room that couldn't be loaded.
    var errorTitle = AlertTitles.changeNotSaved
    /// Placing or moving an annotation by tapping the room model. See RoomReviewModel+Placement.swift.
    var placementSession: ReviewPlacementSession?
    var placementForm: ReviewPlacementForm?
    /// Task 45: the ghost being dragged by a finger, from the finger's first touch to its lift.
    @ObservationIgnored var ghostDrag: PlacementDrag.Grab?
    /// Task 45: the facing when two fingers began to turn a sampler (RoomReviewModel+Turning.swift).
    @ObservationIgnored var handTurnStartYaw: Float?
    /// Task 45: the turn shown on a selected sampler while two fingers turn it, saved when they lift.
    var selectedTurnPreviewRadians: Float = 0
    /// The open "Suggest a Spot" panel. See RoomReviewModel+Suggestions.swift.
    var suggestionState: ReviewSuggestionState?
    /// Task 30: door and window states. See RoomReviewModel+Openings.swift.
    let openingsState: ReviewOpeningsState

    /// Task 33: called with a vent the user placed by hand, to keep it as an answer the detection
    /// learns from. Set by the screen; nil in tests.
    @ObservationIgnored var onVentAddedByHand: (@MainActor (UUID) async -> Void)?
    /// Review of task 103 (minor 2): the drawn plates' middles, worked out once per scene (`drawnVentPoint`).
    @ObservationIgnored private var drawnVentPoints: (revision: Int, points: [UUID: SIMD3<Float>])?
    /// Task 36: finds what the app saw where a vent is placed by hand, and records the answer when
    /// its picture and size are used. Set by the screen; nil in tests.
    @ObservationIgnored var answerRecorder: HVACAnswerRecorder?
    /// Task 36: what the app saw where the new vent is being placed, and whether the user took it.
    var seenCandidate: HVACSeenCandidate?
    var usesSeenCandidate = false

    init(projectID: UUID, roomID: UUID, store: any ProjectStoring, estimator: any AirflowEstimating, flags: FeatureFlags) {
        self.projectID = projectID
        self.roomID = roomID
        self.store = store
        self.estimator = estimator
        self.flags = flags
        self.editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        self.annotations = RoomAnnotations(roomID: roomID)
        self.airflowDocument = AirflowDocument(roomID: roomID)
        self.openingsState = ReviewOpeningsState(store: store, projectID: projectID, roomID: roomID)
    }

    // MARK: Derived

    var hasGeometry: Bool { geometry?.boundsMin != nil }
    var isAirflowAvailable: Bool { ReviewAirflowPolicy.isAvailable(flags: flags) }
    var airflowEstimate: AirflowEstimate? { airflowStatus == .shown ? airflowDocument.estimate : nil }
    var isAirflowEnabled: Bool { airflowDocument.settings.isEnabled }
    var hasNoAirflowVents: Bool {
        guard let estimate = airflowEstimate else { return false }
        return estimate.arrows.isEmpty && estimate.streamlines.isEmpty
    }

    func isCategoryVisible(_ category: String) -> Bool {
        if category == "airflow" { return airflowEstimate != nil && visibility.isVisible(.airflow) }
        return visibility.isCategoryVisible(category)
    }

    var selectedSampler: SamplerAnnotation? {
        guard case .sampler(let id) = selection else { return nil }
        return annotations.samplers.first { $0.id == id }
    }

    var selectedHVAC: HVACAnnotation? {
        guard case .hvac(let id) = selection else { return nil }
        return annotations.hvac.first { $0.id == id }
    }

    /// The file of a vent's reference picture (a confirmed HVAC candidate's picture, Task 18).
    func referencePhotoURL(for hvac: HVACAnnotation) async -> URL? {
        guard let photo = annotations.referencePhoto(for: hvac) else { return nil }
        return await store.fileURL(relativePath: photo.relativePath, projectID: projectID, roomID: roomID)
    }

    func metrics(for sampler: SamplerAnnotation) -> SamplerMetrics {
        DerivedMetrics.samplerMetrics(for: sampler, annotations: annotations, geometry: geometry)
    }

    // MARK: Loading

    func load() async {
        // Audit REV-12: the room, its scan and its annotations are read one by one, so one that can't be read doesn't
        // hide the others, and the screen can say which one it was.
        var failure: (any Error)?
        do {
            room = try await store.loadRoom(projectID: projectID, roomID: roomID)
        } catch {
            failure = error
        }
        do {
            // Task 133: the room model moved into the scan's frame (`CameraRoomModel`), where every position the camera
            // took lies. What is placed or moved here is then in that frame too, as Place Here's is, and the camera's
            // samplers and vents are drawn on the room where they really are.
            // Review 2 of task 133, Minor 3: one reading of scan-alignment.json for the screen; when it couldn't be read,
            // nothing is placed on the model here (`placingRefusal`), whatever a later read says.
            let reading = try await store.readCameraRoomModel(projectID: projectID, roomID: roomID)
            geometry = reading.geometry
            alignmentReading = reading.alignment
            #if DEBUG
            geometry = geometry.map(Self.debugAddingDemoChairs)
            #endif
        } catch {
            scanCouldNotBeRead = true
            failure = failure ?? error
        }
        do {
            annotations = try await editor.load()
        } catch {
            annotationsCouldNotBeRead = true
            failure = failure ?? error
        }
        if let failure {
            AppLog.persistence.error("Room review could not load the room: \(failure.localizedDescription, privacy: .public)")
            errorTitle = AlertTitles.roomNotLoaded
            errorMessage = failure.localizedDescription
        }
        // A broken airflow.json must never keep the room itself from being reviewed (spec §134).
        do {
            airflowDocument = try await store.loadAirflow(projectID: projectID, roomID: roomID)
        } catch {
            AppLog.airflow.error("airflow.json could not be read, airflow stays off: \(error.localizedDescription, privacy: .public)")
            airflowDocument = AirflowDocument(roomID: roomID)
        }
        let objects = geometry?.objects ?? []
        let (models, tops) = await Task.detached(priority: .userInitiated) { () -> ([UUID: FurnitureModel], DrawnFurnitureTops) in
            let models = FurnitureDesigner.models(for: objects)
            return (models, DrawnFurnitureTops(objects: objects, models: models))
        }.value
        furnitureModels = models
        drawnTops = tops
        await loadOpeningStates()
        // A file that can't be read is logged there and shows no sensor; the room still opens.
        co2SensorSpots = CO2SensorSpots.spots(from: await CO2RunningReadings.sessions(ofRoom: roomID, projectID: projectID, store: store, kept: RoomSensorModel.keptSessions))
        isLoaded = true
        frame(viewMode)
        sceneRevision += 1
        if isAirflowAvailable, airflowDocument.settings.isEnabled {
            visibility.set(.airflow, visible: true)
            // Task 55: worked out again on open, also an estimate of an older kind, so the picture matches the
            // legend. "Estimating" shows meanwhile, and no old picture (`airflowEstimate` is nil while computing).
            if ReviewAirflowPolicy.recomputesWhenOpened(airflowDocument) {
                await recomputeAirflow()
            } else {
                airflowStatus = .shown
            }
        }
    }

    // MARK: Camera

    /// The render camera's vertical field of view. The framing and tap math use the same value.
    static let verticalFOVDegrees: Float = 50
    static var verticalFOVRadians: Float { verticalFOVDegrees * .pi / 180 }
    /// Length of the switch between 3D and Top, so the person sees where the view went.
    private static let viewSwitchSeconds: Double = 0.3
    private static let viewSwitchSteps = 18

    /// Size of the 3D view in points, reported by the view whenever it changes.
    private(set) var viewportSize: CGSize = .zero
    /// True from a Reset or a view switch until the person moves the camera, so a rotation
    /// re-frames only a camera nobody has touched.
    private(set) var isCameraFramed = true
    /// Which part of the "3D" and "Top" control is active (`ReviewViewModeRule`).
    private(set) var viewMode: ReviewViewMode = .threeD
    @ObservationIgnored private var cameraAnimation: Task<Void, Never>?

    var viewportAspect: Float {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return 1 }
        return Float(viewportSize.width / viewportSize.height)
    }

    func updateViewport(_ size: CGSize) {
        guard size != viewportSize, size.width > 0, size.height > 0 else { return }
        viewportSize = size
        if isCameraFramed { frame(viewMode) }
    }

    /// Back to the framed starting view of the active mode.
    func resetCamera() {
        viewMode = ReviewViewModeRule.change(from: viewMode, action: .reset).mode
        animateCamera(to: framedCamera(viewMode))
        isCameraFramed = true
    }

    /// A tap on "3D" or "Top". The active part does nothing. Switching to 3D re-frames a camera
    /// nobody moved; a moved one keeps its target and zoom so the person does not lose their place.
    func chooseViewMode(_ mode: ReviewViewMode) {
        let change = ReviewViewModeRule.change(from: viewMode, action: .choose(mode))
        viewMode = change.mode
        guard change.movesCamera else { return }
        viewModeChangedWhilePlacing()
        if mode == .top || isCameraFramed {
            animateCamera(to: framedCamera(mode))
            isCameraFramed = true
            return
        }
        let framed = framedCamera(.threeD)
        var turned = camera
        turned.azimuthRadians = framed.azimuthRadians
        turned.elevationRadians = framed.elevationRadians
        animateCamera(to: turned)
    }

    func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        stopCameraAnimation()
        camera.orbit(deltaAzimuth: deltaAzimuth, deltaElevation: deltaElevation)
        viewMode = ReviewViewModeRule.change(from: viewMode, action: .orbit).mode
        isCameraFramed = false
    }

    func pan(deltaRight: Float, deltaUp: Float) {
        stopCameraAnimation()
        camera.pan(deltaRight: deltaRight, deltaUp: deltaUp)
        viewMode = ReviewViewModeRule.change(from: viewMode, action: .pan).mode
        isCameraFramed = false
    }

    func zoom(scale: Float) {
        stopCameraAnimation()
        camera.zoom(scale: scale)
        viewMode = ReviewViewModeRule.change(from: viewMode, action: .zoom).mode
        isCameraFramed = false
    }

    /// Task 151: the spot two fingers took hold of, kept until they lift, so it stays under them through a pinch and a
    /// drag together (worked out again at every step, a pinch that drifted jumped from a sampler to the wall behind it).
    private var grabbedPoint: SIMD3<Float>?
    /// The whole-room view of the current mode, worked out once when the fingers touch down: pinching out heads back
    /// to it.
    private var pinchHome: OrbitCamera?

    func beginTwoFingerGesture(at point: CGPoint, in size: CGSize) {
        grabbedPoint = spot(at: point, in: size)
        pinchHome = framedCamera(viewMode)
    }

    func endTwoFingerGesture() {
        grabbedPoint = nil
        pinchHome = nil
    }

    /// What is under a view point (`ReviewCameraNavigation.focusPoint`): a sampler or vent near it, else the room.
    private func spot(at point: CGPoint, in size: CGSize) -> SIMD3<Float>? {
        guard size.width > 0, size.height > 0 else { return nil }
        let normalized = SIMD2<Float>(Float(point.x / size.width) * 2 - 1, 1 - Float(point.y / size.height) * 2)
        let markers = annotations.samplers.map(\.transform.position) + annotations.hvac.map(drawnVentPoint)
        return ReviewCameraNavigation.focusPoint(normalized: normalized, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians, projection: projection, geometry: geometry, markers: markers, viewportHeightPoints: Float(size.height))
    }

    /// Task 151: a pinch zooms toward the spot the fingers took hold of (`ReviewCameraNavigation`), and the view's
    /// center stays near the room. `point` is in view points.
    func zoom(scale: Float, at point: CGPoint, in size: CGSize) {
        guard let focus = grabbedPoint ?? spot(at: point, in: size) else { return zoom(scale: scale) }
        stopCameraAnimation()
        let home = pinchHome ?? framedCamera(viewMode)
        camera = keptNearRoom(ReviewCameraNavigation.zoomed(camera, scale: scale, about: focus, home: home))
        viewMode = ReviewViewModeRule.change(from: viewMode, action: .zoom).mode
        isCameraFramed = false
    }

    /// Task 151: a two-finger drag of `delta` points keeps the spot the fingers took hold of under them, on any screen.
    func pan(byPoints delta: CGPoint) {
        stopCameraAnimation()
        let moved = ReviewCameraNavigation.panned(camera, byPoints: SIMD2<Float>(Float(delta.x), Float(delta.y)), grabbing: grabbedPoint ?? camera.target, viewportHeightPoints: Float(viewportSize.height), verticalFOVRadians: Self.verticalFOVRadians, projection: projection)
        guard moved != camera else { return }
        camera = keptNearRoom(moved)
        viewMode = ReviewViewModeRule.change(from: viewMode, action: .pan).mode
        isCameraFramed = false
    }

    private func keptNearRoom(_ camera: OrbitCamera) -> OrbitCamera {
        let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations)
        return ReviewCameraNavigation.keptNearRoom(camera, boundsMin: bounds?.min, boundsMax: bounds?.max)
    }

    /// Task 45: "Top" draws without perspective once the camera looks (nearly) straight down, so
    /// the switch from "3D" animates with perspective and ends as a plan.
    static let orthographicMinimumElevationRadians: Float = 80 * .pi / 180

    var projection: ReviewProjection {
        viewMode == .top && camera.elevationRadians >= Self.orthographicMinimumElevationRadians ? .orthographic : .perspective
    }

    /// Normalized viewport point (-1...1, y up) of a world point, or nil when behind the camera.
    func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
        ReviewCameraFraming.project(point, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians, projection: projection)
    }

    /// Review of task 103 (minor 2): the middle of a vent's plate as the scene draws it (`VentPlateDrawing`), for its
    /// VoiceOver and UI test marker. A register saved at a wall's foot is drawn a few centimeters into the room, so a
    /// tap on a marker at its saved point hit the wall or the floor beside the plate.
    func drawnVentPoint(_ hvac: HVACAnnotation) -> SIMD3<Float> {
        if drawnVentPoints?.revision != sceneRevision {
            let room = VentPlateDrawing.Room(geometry: geometry)
            let points = annotations.hvac.map { ($0.id, VentPlateDrawing.drawn(for: $0, in: room).transform.position) }
            drawnVentPoints = (sceneRevision, Dictionary(points, uniquingKeysWith: { first, _ in first }))
        }
        return drawnVentPoints?.points[hvac.id] ?? hvac.transform.position
    }

    func ray(throughNormalized point: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        ReviewCameraFraming.ray(throughNormalized: point, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians, projection: projection)
    }

    /// The distance that sizes a marker at `point` on screen: the camera distance for every point
    /// without perspective, where nearness does not change size.
    func apparentDistance(to point: SIMD3<Float>) -> Float {
        projection == .orthographic ? camera.distance : simd_distance(camera.position, point)
    }

    /// Camera state as text, exposed as the scene's accessibility value so UI tests can check gestures.
    var cameraDescription: String {
        String(
            format: "az=%.1f el=%.1f dist=%.2f tx=%.2f ty=%.2f tz=%.2f",
            locale: Locale(identifier: "en_US_POSIX"),
            camera.azimuthRadians * 180 / .pi, camera.elevationRadians * 180 / .pi, camera.distance,
            camera.target.x, camera.target.y, camera.target.z
        )
    }

    #if DEBUG
    /// UI tests only (`-reviewDemoChairs`): eight chairs around the demo table, in memory only and
    /// never saved, so a test sees a room with many chairs (task 45).
    private static func debugAddingDemoChairs(_ geometry: RoomGeometry) -> RoomGeometry {
        guard ProcessInfo.processInfo.arguments.contains("-reviewDemoChairs"),
              let table = geometry.objects.first(where: { $0.category == "table" }) else { return geometry }
        let center = table.transform.position
        var added = geometry
        for side in [Float(-1), 1] {
            for x in [Float(-0.6), -0.2, 0.2, 0.6] {
                guard let transform = try? SpatialTransform(translation: SIMD3(center.x + x, 0.45, center.z + side * 0.75)) else { continue }
                added.objects.append(RoomObject(category: "chair", transform: transform, dimensions: CodableVector3(x: 0.42, y: 0.9, z: 0.42)))
            }
        }
        return added
    }

    /// UI tests only: a camera pose that gestures would take many steps to reach.
    func debugSetCamera(_ newCamera: OrbitCamera) {
        stopCameraAnimation()
        camera = newCamera
        viewMode = .threeD
        isCameraFramed = false
    }
    #endif

    /// Immediate, for loading and for a viewport change of a camera nobody moved.
    private func frame(_ mode: ReviewViewMode) {
        stopCameraAnimation()
        viewMode = mode
        camera = framedCamera(mode)
        isCameraFramed = true
    }

    /// A short eased move, so a switch reads as the camera going somewhere rather than a jump.
    func animateCamera(to end: OrbitCamera) {
        stopCameraAnimation()
        let start = camera
        cameraAnimation = Task { [weak self] in
            for step in 1...Self.viewSwitchSteps {
                try? await Task.sleep(for: .seconds(Self.viewSwitchSeconds / Double(Self.viewSwitchSteps)))
                guard !Task.isCancelled, let self else { return }
                let t = Float(step) / Float(Self.viewSwitchSteps)
                self.camera = start.interpolated(to: end, fraction: t * t * (3 - 2 * t))
            }
        }
    }

    private func stopCameraAnimation() {
        cameraAnimation?.cancel()
        cameraAnimation = nil
    }

    private func framedCamera(_ mode: ReviewViewMode) -> OrbitCamera {
        guard let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations) else { return ReviewCameraFraming.defaultCamera }
        return ReviewCameraFraming.camera(
            boundsMin: bounds.min,
            boundsMax: bounds.max,
            fitting: ReviewSceneBounds.framingPoints(geometry: geometry, annotations: annotations),
            viewportAspect: viewportAspect,
            verticalFOVRadians: Self.verticalFOVRadians,
            topView: mode == .top,
            projection: mode == .top ? .orthographic : .perspective
        )
    }

    // MARK: Selection

    func select(annotationID: UUID) {
        if annotations.samplers.contains(where: { $0.id == annotationID }) {
            selection = .sampler(annotationID)
        } else if annotations.hvac.contains(where: { $0.id == annotationID }) {
            selection = .hvac(annotationID)
        }
    }

    // MARK: Airflow

    /// Design D (review D, J31): switching on shows the estimate at once, without an alert first;
    /// the panel's one line and the legend say it is an estimate.
    func setAirflowEnabled(_ enabled: Bool) {
        guard isAirflowAvailable else { return }
        let settings = enabled ? ReviewAirflowPolicy.switchedOn(airflowDocument.settings) : airflowDocument.settings
        Task { await applyAirflowEnabled(enabled, settings: settings) }
    }

    // MARK: Task 27 airflow detail

    /// Less, Normal, or More pathways. Stored in airflow.json and recomputed off the main actor.
    func setAirflowDetail(_ detail: AirflowDetail) {
        guard detail != airflowDocument.settings.detail else { return }
        airflowDocument.settings.detail = detail
        Task {
            if airflowDocument.settings.isEnabled {
                await recomputeAirflow()
            } else {
                await saveAirflowDocument()
            }
        }
    }

    #if DEBUG
    /// What the scene draws for the estimate, for UI tests only. Never shown on screen.
    var airflowDrawnDescription: String {
        guard let estimate = airflowEstimate else { return "" }
        return "pathways=\(AirflowRenderer.drawnPathwayCount(estimate)) gridArrows=\(estimate.gridArrows?.count ?? 0)"
    }
    #endif

    /// Task 34: the legend says that warm and cool air move differently only when there is a supply.
    var hasSupply: Bool { annotations.hvac.contains { $0.type == .supply } }

    // MARK: End of task 27 airflow detail

    /// The number of the newest airflow request (`recomputeAirflow`).
    @ObservationIgnored private var airflowRequest = 0

    private func applyAirflowEnabled(_ enabled: Bool, settings: AirflowSettings) async {
        var updated = settings
        updated.isEnabled = enabled
        airflowDocument.settings = updated
        visibility.set(.airflow, visible: enabled)
        if enabled {
            await recomputeAirflow()
        } else {
            // A run still under way is not kept: the switch is off. The estimate it was to replace may be of vents
            // that changed since, so it goes too (audit PLACE-6).
            if airflowStatus == .computing { airflowDocument.estimate = nil }
            airflowRequest += 1
            airflowStatus = .off
            sceneRevision += 1
            await saveAirflowDocument()
        }
    }

    private func recomputeAirflow() async {
        // Audit PLACE-7, REV-3: every request has a number, and only the newest one's result is kept. A change made
        // while one is worked out starts a newer one (`airflowInputChanged`), so the picture and airflow.json always
        // end with the vents, doors and detail as they are now, whichever run finishes last.
        airflowRequest += 1
        let request = airflowRequest
        airflowStatus = .computing
        let input = AirflowInput(
            geometry: openings.currentGeometry(geometry),
            hvac: annotations.hvac,
            settings: airflowDocument.settings,
            includeStreamlines: ReviewAirflowPolicy.includesStreamlines(airflowDocument.settings)
        )
        let outcome = await AirflowEstimationRunner.estimate(input, using: estimator)
        guard request == airflowRequest else { return }
        switch outcome {
        case .success(let estimate):
            airflowDocument.estimate = estimate
            airflowStatus = airflowDocument.settings.isEnabled ? .shown : .off
            // Task b85: a vent the estimate still had to put on a surface is recorded, never shown.
            await VentMoveRecording.recordEstimateFallback(input: input, store: store, projectID: projectID, roomID: roomID)
        case .failure(let error):
            // Airflow fails, airflow hides; the rest of the review keeps working (spec §134).
            AppLog.airflow.error("Airflow estimate failed: \(error.localizedDescription, privacy: .public)")
            // Never keep an estimate that no longer matches the vents, in airflow.json or in exports.
            airflowDocument.estimate = nil
            airflowStatus = .failed
        }
        sceneRevision += 1
        await saveAirflowDocument()
    }

    private func saveAirflowDocument() async {
        do {
            try await store.saveAirflow(airflowDocument, projectID: projectID)
        } catch {
            AppLog.airflow.error("airflow.json could not be saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Task 30: a door or window changed state, so the drawing and the air movement estimate follow.
    func openingStatesChanged() async {
        sceneRevision += 1
        await airflowInputChanged()
    }

    /// Something the estimate is made from was saved: shown, it is worked out again; otherwise the old one goes, in
    /// memory and in airflow.json, so neither the picture nor an export keeps arrows of vents or doors that changed
    /// (audit PLACE-6, REV-2).
    private func airflowInputChanged() async {
        if airflowStatus == .shown || airflowStatus == .failed || airflowStatus == .computing {
            await recomputeAirflow()
        } else if airflowDocument.estimate != nil {
            airflowDocument.estimate = nil
            await saveAirflowDocument()
        }
    }

    // MARK: Editing

    func saveSampler(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm) async -> Bool {
        await performEdit {
            try await editor.applySamplerEdit(id: id, values: values, originalValues: originalValues, position: position, now: Date())
        }
    }

    func saveHVAC(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm) async -> Bool {
        await performEdit(affectsAirflow: true) {
            try await editor.applyHVACEdit(id: id, form: form, position: position, now: Date())
        }
    }

    /// Audit REV-12: the scan exists but its file couldn't be read (not "no scan yet").
    private(set) var scanCouldNotBeRead = false
    /// Audit REV-12: annotations.json couldn't be read, so the lists are not "empty".
    private(set) var annotationsCouldNotBeRead = false

    /// Audit REV-11: the error of a failed save, handed to the sheet that shows it, so the alert under the sheet doesn't
    /// show it again after Cancel.
    func takeErrorMessage() -> String? {
        defer { errorMessage = nil }
        return errorMessage
    }

    /// Audit REV-10: true while a delete is saved (and the airflow worked out again), so the inspector's buttons are off.
    var isDeletingSelection = false

    /// Audit REV-10: Edit and Delete are off while a Move or a delete of the selection runs.
    var inspectorActionsAreLocked: Bool { placementSession != nil || isDeletingSelection }

    func deleteSelection() async {
        guard !isDeletingSelection else { return }
        isDeletingSelection = true
        defer { isDeletingSelection = false }
        let deleted: Bool
        switch selection {
        case .sampler(let id):
            deleted = await performEdit(onSaved: { self.selection = nil }) { try await editor.deleteSampler(id: id) }
        case .hvac(let id):
            let vent = annotations.hvac.first { $0.id == id }
            // Audit REV-10: the selection goes as soon as the delete is saved, before the airflow is worked out again.
            deleted = await performEdit(affectsAirflow: true, onSaved: { self.selection = nil }) { try await editor.deleteHVAC(id: id) }
            // Bug hunt 4: a vent the scan found takes its confirmed answer and its answered picture with it. Its spot
            // and the candidates joined with it are free the next time the scan's detection starts.
            if deleted, let vent {
                let outcome = await HVACAnswerRecording.takeBackConfirmation(of: vent, projectStore: store)
                AppLog.record("hvac", "deleted vent answer taken back \(outcome.rawValue)")
            }
        case nil:
            return
        }
        if deleted { selection = nil }
    }

    /// Runs one edit, then refreshes from what the editor actually saved. A failed save leaves the
    /// stored annotations unchanged and says so (spec §140).
    func performEdit(affectsAirflow: Bool = false, onSaved: () -> Void = {}, _ edit: () async throws -> Void) async -> Bool {
        var succeeded = true
        do {
            try await edit()
        } catch let refusal as HandPlacedFrameError {
            // Task 133, review 2: its own text, once, as the camera screen says it for this room.
            AppLog.record("review", "edit refused: scan-alignment.json can't be read")
            errorMessage = refusal.text
            succeeded = false
        } catch {
            AppLog.persistence.error("Review edit failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "The change couldn't be saved: \(error.localizedDescription) Try again (the room is still saved as it was)."
            succeeded = false
        }
        annotations = await editor.current
        sceneRevision += 1
        if succeeded { onSaved() }
        if affectsAirflow {
            await airflowInputChanged()
        }
        return succeeded
    }
}
