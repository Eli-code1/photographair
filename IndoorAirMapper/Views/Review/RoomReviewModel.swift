import Foundation
import Observation
import simd
import IndoorAirMapperCore

enum ReviewSegment: String, CaseIterable, Identifiable {
    case room = "Room", samplers = "Samplers", hvac = "HVAC", airflow = "Airflow"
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
    private let editor: AnnotationEditor

    private(set) var room: RoomRecord?
    private(set) var geometry: RoomGeometry?
    private(set) var annotations: RoomAnnotations
    private(set) var airflowDocument: AirflowDocument
    private(set) var airflowStatus: ReviewAirflowStatus = .off
    private(set) var isLoaded = false
    /// Bumped whenever the scene content changes, so the 3D view rebuilds only when it must.
    private(set) var sceneRevision = 0

    var flags: FeatureFlags
    private(set) var camera = ReviewCameraFraming.defaultCamera
    var visibility = ReviewLayerVisibility()
    var selection: ReviewSelection?
    var isShowingAirflowDisclaimer = false
    var errorMessage: String?

    init(projectID: UUID, roomID: UUID, store: any ProjectStoring, estimator: any AirflowEstimating, flags: FeatureFlags) {
        self.projectID = projectID
        self.roomID = roomID
        self.store = store
        self.estimator = estimator
        self.flags = flags
        self.editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        self.annotations = RoomAnnotations(roomID: roomID)
        self.airflowDocument = AirflowDocument(roomID: roomID)
    }

    // MARK: Derived

    var hasGeometry: Bool { geometry?.boundsMin != nil }
    var isAirflowAvailable: Bool { ReviewAirflowPolicy.isAvailable(flags: flags) }
    var airflowEstimate: AirflowEstimate? { airflowStatus == .shown ? airflowDocument.estimate : nil }
    var isAirflowEnabled: Bool { airflowDocument.settings.isEnabled }
    var streamlinesAllowed: Bool { flags.airflowStreamlines }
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

    func metrics(for sampler: SamplerAnnotation) -> SamplerMetrics {
        DerivedMetrics.samplerMetrics(for: sampler, annotations: annotations, geometry: geometry)
    }

    // MARK: Loading

    func load() async {
        do {
            room = try await store.loadRoom(projectID: projectID, roomID: roomID)
            geometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
            annotations = try await editor.load()
        } catch {
            AppLog.persistence.error("Room review could not load the room: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
        }
        // A broken airflow.json must never keep the room itself from being reviewed (spec §134).
        do {
            airflowDocument = try await store.loadAirflow(projectID: projectID, roomID: roomID)
        } catch {
            AppLog.airflow.error("airflow.json could not be read, airflow stays off: \(error.localizedDescription, privacy: .public)")
            airflowDocument = AirflowDocument(roomID: roomID)
        }
        isLoaded = true
        resetCamera()
        sceneRevision += 1
        if isAirflowAvailable, airflowDocument.settings.isEnabled {
            visibility.set(.airflow, visible: true)
            await recomputeAirflow()
        }
    }

    // MARK: Camera

    enum FramingMode { case perspective, top }

    /// The render camera's vertical field of view. The framing and tap math use the same value.
    static let verticalFOVDegrees: Float = 50
    static var verticalFOVRadians: Float { verticalFOVDegrees * .pi / 180 }

    /// Size of the 3D view in points, reported by the view whenever it changes.
    private(set) var viewportSize: CGSize = .zero
    /// True from a Reset or Top until the person moves the camera, so a rotation re-frames only a
    /// camera nobody has touched.
    private(set) var isCameraFramed = true
    private var framingMode: FramingMode = .perspective

    var viewportAspect: Float {
        guard viewportSize.width > 0, viewportSize.height > 0 else { return 1 }
        return Float(viewportSize.width / viewportSize.height)
    }

    func updateViewport(_ size: CGSize) {
        guard size != viewportSize, size.width > 0, size.height > 0 else { return }
        viewportSize = size
        if isCameraFramed { frame(framingMode) }
    }

    func resetCamera() { frame(.perspective) }
    func showTopView() { frame(.top) }

    /// Back to the three-quarter angles. A camera nobody moved is re-framed; a moved one keeps its
    /// target and zoom so the person does not lose their place.
    func showPerspective() {
        if isCameraFramed {
            frame(.perspective)
            return
        }
        let framed = framedCamera(.perspective)
        camera.azimuthRadians = framed.azimuthRadians
        camera.elevationRadians = framed.elevationRadians
    }

    func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        camera.orbit(deltaAzimuth: deltaAzimuth, deltaElevation: deltaElevation)
        isCameraFramed = false
    }

    func pan(deltaRight: Float, deltaUp: Float) {
        camera.pan(deltaRight: deltaRight, deltaUp: deltaUp)
        isCameraFramed = false
    }

    func zoom(scale: Float) {
        camera.zoom(scale: scale)
        isCameraFramed = false
    }

    /// Normalized viewport point (-1...1, y up) of a world point, or nil when behind the camera.
    func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
        ReviewCameraFraming.project(point, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians)
    }

    func ray(throughNormalized point: SIMD2<Float>) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        ReviewCameraFraming.ray(throughNormalized: point, camera: camera, viewportAspect: viewportAspect, verticalFOVRadians: Self.verticalFOVRadians)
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

    private func frame(_ mode: FramingMode) {
        framingMode = mode
        camera = framedCamera(mode)
        isCameraFramed = true
    }

    private func framedCamera(_ mode: FramingMode) -> OrbitCamera {
        guard let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations) else { return ReviewCameraFraming.defaultCamera }
        return ReviewCameraFraming.camera(
            boundsMin: bounds.min,
            boundsMax: bounds.max,
            viewportAspect: viewportAspect,
            verticalFOVRadians: Self.verticalFOVRadians,
            topView: mode == .top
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

    /// Switching on asks for the spec §59 disclaimer the first time for this room.
    func setAirflowEnabled(_ enabled: Bool) {
        guard isAirflowAvailable else { return }
        if enabled, ReviewAirflowPolicy.needsDisclaimer(airflowDocument.settings) {
            isShowingAirflowDisclaimer = true
            return
        }
        Task { await applyAirflowEnabled(enabled, settings: airflowDocument.settings) }
    }

    func acknowledgeAirflowDisclaimer() {
        isShowingAirflowDisclaimer = false
        Task { await applyAirflowEnabled(true, settings: ReviewAirflowPolicy.acknowledgedAndEnabled(airflowDocument.settings)) }
    }

    func setShowStreamlines(_ show: Bool) {
        airflowDocument.settings.showStreamlines = show
        Task {
            if airflowDocument.settings.isEnabled {
                await recomputeAirflow()
            } else {
                await saveAirflowDocument()
            }
        }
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

    // MARK: End of task 27 airflow detail

    private func applyAirflowEnabled(_ enabled: Bool, settings: AirflowSettings) async {
        var updated = settings
        updated.isEnabled = enabled
        airflowDocument.settings = updated
        visibility.set(.airflow, visible: enabled)
        if enabled {
            await recomputeAirflow()
        } else {
            airflowStatus = .off
            sceneRevision += 1
            await saveAirflowDocument()
        }
    }

    private func recomputeAirflow() async {
        airflowStatus = .computing
        let input = AirflowInput(
            geometry: geometry,
            hvac: annotations.hvac,
            settings: airflowDocument.settings,
            includeStreamlines: ReviewAirflowPolicy.includesStreamlines(flags: flags, settings: airflowDocument.settings)
        )
        switch await AirflowEstimationRunner.estimate(input, using: estimator) {
        case .success(let estimate):
            airflowDocument.estimate = estimate
            airflowStatus = airflowDocument.settings.isEnabled ? .shown : .off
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

    // MARK: Editing

    func saveSampler(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm) async -> Bool {
        guard let sampler = annotations.samplers.first(where: { $0.id == id }) else { return false }
        return await performEdit {
            if values != originalValues {
                try await editor.updateSampler(id: id, values: values, now: Date())
            }
            if let moved = position.movedTransform(from: sampler.transform) {
                try await editor.moveSampler(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: Date())
            }
        }
    }

    func saveHVAC(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm) async -> Bool {
        guard let hvac = annotations.hvac.first(where: { $0.id == id }), let updated = form.applied(to: hvac) else { return false }
        return await performEdit(affectsAirflow: true) {
            if updated != hvac {
                try await editor.updateHVAC(updated, now: Date())
            }
            if let moved = position.movedTransform(from: hvac.transform) {
                try await editor.moveHVAC(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: Date())
            }
        }
    }

    func deleteSelection() async {
        let deleted: Bool
        switch selection {
        case .sampler(let id):
            deleted = await performEdit { try await editor.deleteSampler(id: id) }
        case .hvac(let id):
            deleted = await performEdit(affectsAirflow: true) { try await editor.deleteHVAC(id: id) }
        case nil:
            return
        }
        if deleted { selection = nil }
    }

    /// Runs one edit, then refreshes from what the editor actually saved. A failed save leaves the
    /// stored annotations unchanged and says so (spec §140).
    private func performEdit(affectsAirflow: Bool = false, _ edit: () async throws -> Void) async -> Bool {
        var succeeded = true
        do {
            try await edit()
        } catch {
            AppLog.persistence.error("Review edit failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = "The change could not be saved: \(error.localizedDescription) The room is still saved as it was. Try again."
            succeeded = false
        }
        annotations = await editor.current
        sceneRevision += 1
        if affectsAirflow, airflowStatus == .shown || airflowStatus == .failed {
            await recomputeAirflow()
        }
        return succeeded
    }
}
