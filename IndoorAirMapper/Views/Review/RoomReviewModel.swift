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
    var camera = OrbitCamera(target: .zero, distance: 8, azimuthRadians: .pi / 4, elevationRadians: .pi / 6)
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

    /// `OrbitCamera` frames with 1.5 times the box diagonal so the whole box is always in view for
    /// any field of view. With the review's 60 degree horizontal view that leaves the room small in
    /// the middle, so the review moves in to fill the view while keeping every wall on screen.
    private static let framingZoom: Float = 0.7

    func resetCamera() {
        guard let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations) else { return }
        camera = OrbitCamera.framing(boundsMin: bounds.min, boundsMax: bounds.max)
        camera.zoom(scale: Self.framingZoom)
    }

    func showTopView() {
        guard let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations) else { return }
        camera = OrbitCamera.topView(boundsMin: bounds.min, boundsMax: bounds.max)
        camera.zoom(scale: Self.framingZoom)
    }

    /// Perspective keeps the current target and zoom and only restores the three-quarter angles.
    func showPerspective() {
        guard let bounds = ReviewSceneBounds.bounds(geometry: geometry, annotations: annotations) else { return }
        let framing = OrbitCamera.framing(boundsMin: bounds.min, boundsMax: bounds.max)
        camera.azimuthRadians = framing.azimuthRadians
        camera.elevationRadians = framing.elevationRadians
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
        switch selection {
        case .sampler(let id):
            _ = await performEdit { try await editor.deleteSampler(id: id) }
        case .hvac(let id):
            _ = await performEdit(affectsAirflow: true) { try await editor.deleteHVAC(id: id) }
        case nil:
            return
        }
        selection = nil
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
