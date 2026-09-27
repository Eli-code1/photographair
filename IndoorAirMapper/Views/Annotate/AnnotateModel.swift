import CoreGraphics
import Foundation
import IndoorAirMapperCore
import Observation
import UIKit
import simd

/// State and actions of the live AR annotation screen (spec §19 to §25, §36, §39, §46).
///
/// Every position comes from `environment.raycaster` against the shared session, and every change
/// is saved at once through the room's `AnnotationEditor` (spec §94). Nothing is stored when a
/// raycast fails, and placing is checked again immediately before each save
/// (docs/AR-SESSION-RULES.md rule 4), because a form can stay open while tracking degrades.
@MainActor
@Observable
final class AnnotateModel {
    enum Mode: Equatable {
        case idle
        case placingSampler
        case placingHVAC(HVACType)
        /// Two opposite corners of the vent in `pendingHVAC`. `firstCorner` is nil until one is set.
        case measuringVentSize(firstCorner: SIMD3<Float>?)
        case measuring
        case placingReferencePoint
        case moving(UUID)
    }

    enum Sheet: String, Identifiable {
        case samplerForm, hvacForm, referencePointForm, photoForm, editSampler, editHVAC, hvacCandidates
        var id: String { rawValue }
    }

    struct PendingSampler {
        var hit: RaycastHit
        var values = SamplerFormValues()
    }

    struct PendingHVAC {
        var type: HVACType
        var placement: ManualHVACPlacement
        var trackingQuality: TrackingQuality
        var size: VentSize?
        var dischargePattern: DischargePattern = .unknown
        var notes = ""
    }

    struct PendingReferencePoint {
        var hit: RaycastHit
        var label = ""
    }

    struct PendingPhoto {
        var photo: EncodedPhoto
        var cameraTransform: SpatialTransform?
        var category: PhotoCategory = .roomOverview
        var note = ""
    }

    enum Selected {
        case sampler(SamplerAnnotation)
        case hvac(HVACAnnotation)
        case measurement(MeasurementAnnotation)
        case referencePoint(ReferencePointAnnotation)
    }

    static let ventCornersMessage = "Those two corners do not span the vent. Place two opposite corners of the vent and try again."
    static let samePointMessage = "Point B is at the same spot as point A. Aim at the other end and try again."

    let projectID: UUID
    let roomID: UUID
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let editor: AnnotationEditor
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var hasPrepared = false
    #if DEBUG
    /// Set by the AR view: the world transform of each marker root by annotation id, so the
    /// device self test can check that markers sit exactly at the stored transforms.
    @ObservationIgnored var markerWorldTransforms: () -> [UUID: simd_float4x4] = { [:] }
    #endif

    private(set) var annotations: RoomAnnotations
    /// Bumped after every change the AR view must redraw markers for.
    private(set) var markerRevision = 0
    private(set) var isPreparing = true
    private(set) var isSaving = false
    /// `isPlacementAllowed` reads the newest frame and is not observable, so it is sampled here.
    private(set) var isPlacementAllowedNow = false
    /// Set while placing is locked by the alignment check and the user may record a choice to
    /// continue, as on the scan completion screen.
    private(set) var continuableVerdict: ScanAlignmentVerdict?

    var mode: Mode = .idle
    var sheet: Sheet?
    var message: String?
    var selectedID: UUID?
    var isChoosingHVACType = false
    @ObservationIgnored private var startsManualHVACAfterSheet = false
    var measurement = MeasurementSession()
    var pendingSampler: PendingSampler?
    var pendingHVAC: PendingHVAC?
    var pendingReferencePoint: PendingReferencePoint?
    var pendingPhoto: PendingPhoto?
    /// Set by the AR view. The captured image is always in sensor landscape orientation.
    var interfaceOrientation: UIInterfaceOrientation = .landscapeRight

    init(projectID: UUID, roomID: UUID, environment: AppEnvironment) {
        self.projectID = projectID
        self.roomID = roomID
        self.environment = environment
        editor = AnnotationEditor(store: environment.projectStore, projectID: projectID, roomID: roomID)
        annotations = RoomAnnotations(roomID: roomID)
    }

    var sessionManager: ARSessionManager { environment.arSessionManager }

    /// The session holds the coordinate frame of this room. Without it nothing can be placed in AR.
    var isRoomActive: Bool { sessionManager.activeRoomID == roomID }

    var toolbarState: AnnotateToolbarState {
        AnnotateToolbarState(
            isRoomActive: isRoomActive,
            isPlacementAllowed: isPlacementAllowedNow,
            hasCameraFrame: sessionManager.trackingQuality != .unknown,
            isBusy: isPreparing || isSaving || sheet != nil,
            automaticHVACDetectionEnabled: environment.featureFlags.automaticHVACDetection
        )
    }

    var canPlace: Bool { AnnotateToolbarPolicy.canPlace(state: toolbarState) }

    /// The one message that explains why placing is not possible now, from the session manager.
    var placementStatusMessage: String? {
        if let block = sessionManager.placementBlockMessage { return block }
        if sessionManager.worldFrameState == .lost { return ARSessionManager.worldFrameLostMessage }
        return sessionManager.trackingMessage
    }

    // MARK: - Lifecycle

    /// Loads the annotations, continues the annotation configuration if the camera is off, waits
    /// for the frame of the scan, and lets the alignment gate decide (rules 2 and 5).
    func prepare() async {
        guard !hasPrepared else { return }
        hasPrepared = true
        defer { isPreparing = false }
        do {
            annotations = try await editor.load()
            markerRevision += 1
        } catch {
            message = "The saved annotations could not be read: \(error.localizedDescription) Close and try again."
        }
        guard isRoomActive else { return }
        startRefreshing()
        if sessionManager.trackingCondition == .noFrame || sessionManager.worldFrameState == .lost {
            sessionManager.runAnnotationConfiguration()
        }
        if await sessionManager.waitForWorldFrame() {
            await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
            continuableVerdict = await continuableDocument()?.result.verdict
        }
        refreshPlacementAllowed()
    }

    /// Leaving the screen switches the camera off. The room keeps its coordinate frame, so
    /// "Annotate in AR" can continue it while the app runs.
    func close() {
        refreshTask?.cancel()
        refreshTask = nil
        guard isRoomActive else { return }
        environment.hvacPipeline.stop()
        sessionManager.pause()
    }

    /// Records "Continue Anyway" or "Continue" for a scan that did not pass or could not run the
    /// alignment check, exactly as the scan completion screen does.
    func continueDespiteAlignment() async {
        guard let document = await continuableDocument() else { return }
        _ = await gate.recordChoice(for: document, projectID: projectID)
        continuableVerdict = await continuableDocument()?.result.verdict
        refreshPlacementAllowed()
    }

    /// The same button titles as the scan completion screen.
    var continueChoiceTitle: String? {
        switch continuableVerdict {
        case .suspect: return "Continue Anyway"
        case .insufficientData: return "Continue"
        case .aligned, nil: return nil
        }
    }

    private var gate: ScanAlignmentGate {
        ScanAlignmentGate(store: environment.projectStore, sessionManager: sessionManager, sampler: RaycastService(sessionManager: sessionManager))
    }

    private func continuableDocument() async -> ScanAlignmentDocument? {
        guard let document = await gate.storedDocument(projectID: projectID, roomID: roomID), !document.allowsPlacement else { return nil }
        switch document.result.verdict {
        case .suspect, .insufficientData: return document
        case .aligned: return nil
        }
    }

    private func startRefreshing() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshPlacementAllowed()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func refreshPlacementAllowed() {
        let allowed = sessionManager.isPlacementAllowed
        if isPlacementAllowedNow != allowed { isPlacementAllowedNow = allowed }
    }

    // MARK: - Tools

    func choose(_ tool: AnnotateTool) {
        guard AnnotateToolbarPolicy.isEnabled(tool, state: toolbarState) else { return }
        selectedID = nil
        measurement.discard()
        switch tool {
        case .sampler: mode = .placingSampler
        case .hvac: isChoosingHVACType = true
        case .measure: mode = .measuring
        case .photo: capturePhoto()
        case .referencePoint: mode = .placingReferencePoint
        case .hvacCandidates:
            mode = .idle
            sheet = .hvacCandidates
        }
    }

    func chooseHVACType(_ type: HVACType) {
        selectedID = nil
        mode = .placingHVAC(type)
    }

    /// For the HVAC candidate review (Task 13): "Add Missed HVAC Feature" (spec §36) closes the
    /// review and starts manual placement here.
    func beginManualHVACPlacement() {
        mode = .idle
        if sheet == .hvacCandidates {
            // The type choice is shown once the review sheet is gone (`sheetDismissed`), because
            // a dialog cannot be presented while the sheet is still animating away.
            startsManualHVACAfterSheet = true
            sheet = nil
        } else {
            isChoosingHVACType = true
        }
    }

    func cancelMode() {
        if case .measuringVentSize = mode {
            // Back to the vent form, whose values are kept.
            mode = .idle
            sheet = .hvacForm
            return
        }
        mode = .idle
        measurement.discard()
    }

    /// The candidate review may confirm vents through its own editor, so the stored file is read
    /// again when it closes. This editor made no change while the review was open.
    func sheetDismissed(_ dismissed: Sheet?) async {
        if startsManualHVACAfterSheet {
            startsManualHVACAfterSheet = false
            isChoosingHVACType = true
        }
        if dismissed == .hvacCandidates {
            await reload()
        }
    }

    // MARK: - Placing

    var hint: String? {
        switch mode {
        case .idle: return nil
        case .placingSampler: return "Aim at the sampler"
        case .placingHVAC(let type): return "Aim at the center of the \(ReviewInspectorFormatter.title(for: type).lowercased()) vent"
        case .measuringVentSize(let first): return first == nil ? "Aim at one corner of the vent" : "Aim at the opposite corner"
        case .measuring: return measurement.distanceText ?? "Aim at the first point"
        case .placingReferencePoint: return "Aim at a fixed landmark, such as a door frame corner"
        case .moving: return "Aim at the new position"
        }
    }

    var placeButtonTitle: String? {
        switch mode {
        case .idle: return nil
        case .placingSampler: return "Place Sampler"
        case .placingHVAC: return "Place"
        case .measuringVentSize(let first): return first == nil ? "Set Corner 1" : "Set Corner 2"
        case .measuring: return measurement.nextPointTitle
        case .placingReferencePoint: return "Place Reference Point"
        case .moving: return "Place Here"
        }
    }

    /// `normalizedImagePoint` nil means the screen center (the reticle). The self test passes
    /// other image points through the same code.
    func place(normalizedImagePoint: CGPoint? = nil) {
        guard canPlace else {
            message = placementStatusMessage ?? PlacementError.trackingTooPoor.errorDescription
            return
        }
        let result = normalizedImagePoint.map { environment.raycaster.raycast(normalizedImagePoint: $0) }
            ?? environment.raycaster.raycastFromScreenCenter()
        switch result {
        case .failure(let error):
            // Spec §138: say so and store nothing.
            message = error == .trackingTooPoor ? (placementStatusMessage ?? error.errorDescription) : error.errorDescription
        case .success(let hit):
            handle(hit)
        }
    }

    private func handle(_ hit: RaycastHit) {
        switch mode {
        case .idle:
            return
        case .placingSampler:
            pendingSampler = PendingSampler(hit: hit)
            mode = .idle
            sheet = .samplerForm
        case .placingHVAC(let type):
            guard let placement = ManualHVACPlacement.make(position: hit.position, normal: hit.normal) else {
                message = PlacementError.invalidTransform.errorDescription
                return
            }
            pendingHVAC = PendingHVAC(type: type, placement: placement, trackingQuality: hit.trackingQuality, dischargePattern: .unknown)
            mode = .idle
            sheet = .hvacForm
        case .measuringVentSize(let first):
            guard let first else {
                mode = .measuringVentSize(firstCorner: hit.position)
                return
            }
            guard let pending = pendingHVAC,
                  let size = VentSizeFromCorners.size(cornerA: first, cornerB: hit.position, plane: pending.placement.transform) else {
                message = Self.ventCornersMessage
                mode = .measuringVentSize(firstCorner: nil)
                return
            }
            pendingHVAC?.size = size
            mode = .idle
            sheet = .hvacForm
        case .measuring:
            if !measurement.setPoint(hit.position, trackingQuality: hit.trackingQuality) {
                message = Self.samePointMessage
            }
        case .placingReferencePoint:
            pendingReferencePoint = PendingReferencePoint(hit: hit)
            mode = .idle
            sheet = .referencePointForm
        case .moving(let id):
            mode = .idle
            Task { await relocate(id: id, to: hit) }
        }
        markerRevision += 1
    }

    /// Starts the "Measure size" step from the vent form. Needs the measured plane of the vent.
    func beginVentSizeMeasurement() {
        guard pendingHVAC?.placement.surfaceNormal != nil else { return }
        sheet = nil
        mode = .measuringVentSize(firstCorner: nil)
    }

    // MARK: - Saving new annotations

    func saveSampler() async -> Bool {
        guard let pending = pendingSampler else { return false }
        let provenance = AnnotationProvenance(
            placementMethod: .lidarRaycast,
            classificationMethod: .userEntered,
            detectionMethod: .manual,
            estimated: false,
            trackingQualityAtPlacement: pending.hit.trackingQuality
        )
        let saved = await performPlacementSave {
            try await self.editor.addSampler(values: pending.values, transform: pending.hit.transform, surfaceNormal: pending.hit.normal, provenance: provenance, now: Date())
        }
        if saved { pendingSampler = nil }
        return saved
    }

    func saveHVAC() async -> Bool {
        guard let pending = pendingHVAC else { return false }
        let saved = await performPlacementSave {
            let added = try await self.editor.addManualHVAC(
                type: pending.type,
                transform: pending.placement.transform,
                surfaceNormal: pending.placement.surfaceNormal,
                widthMeters: pending.size?.widthMeters,
                heightMeters: pending.size?.heightMeters,
                trackingQuality: pending.trackingQuality,
                now: Date()
            )
            let trimmedNotes = pending.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let pattern: DischargePattern = pending.type == .supply ? pending.dischargePattern : .unknown
            if pattern != added.dischargePattern || !trimmedNotes.isEmpty {
                var details = added
                details.dischargePattern = pattern
                details.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
                try await self.editor.updateHVAC(details, now: Date())
            }
        }
        if saved { pendingHVAC = nil }
        return saved
    }

    func saveMeasurement() async {
        guard case .bothPoints(let a, let b) = measurement.stage, let quality = measurement.trackingQuality else { return }
        let saved = await performPlacementSave {
            try await self.editor.addMeasurement(pointA: a, pointB: b, label: nil, trackingQuality: quality, now: Date())
        }
        if saved {
            measurement.discard()
            mode = .idle
        }
    }

    func saveReferencePoint() async -> Bool {
        guard let pending = pendingReferencePoint else { return false }
        let saved = await performPlacementSave {
            try await self.editor.addReferencePoint(label: pending.label, transform: pending.hit.transform, trackingQuality: pending.hit.trackingQuality, now: Date())
        }
        if saved { pendingReferencePoint = nil }
        return saved
    }

    func discardPending() {
        pendingSampler = nil
        pendingHVAC = nil
        pendingReferencePoint = nil
        pendingPhoto = nil
        sheet = nil
        markerRevision += 1
    }

    // MARK: - Photo

    /// Spec §46. The frame is used only inside this function. The camera image goes into a
    /// CIImage that the encoder owns, so the pixel buffer is released when encoding ends.
    func capturePhoto() {
        guard let frame = sessionManager.currentFrameWhileRunning else {
            message = PhotoEncoder.noFrameMessage
            return
        }
        let pose: SpatialTransform? = AnnotateToolbarPolicy.recordsCameraPose(state: toolbarState)
            ? try? SpatialTransform(validating: frame.camera.transform)
            : nil
        let source = PhotoEncoder.Source(pixelBuffer: frame.capturedImage, interfaceOrientation: interfaceOrientation)
        isSaving = true
        Task {
            let encoded = await PhotoEncoder.encode(source)
            isSaving = false
            guard let encoded else {
                message = PhotoEncoder.encodingFailedMessage
                return
            }
            pendingPhoto = PendingPhoto(photo: encoded, cameraTransform: pose)
            sheet = .photoForm
        }
    }

    func savePhoto() async -> Bool {
        guard let pending = pendingPhoto else { return false }
        let saved = await performSave(what: "photo") {
            try await self.editor.addPhoto(
                imageData: pending.photo.data,
                fileExtension: pending.photo.fileExtension,
                category: pending.category,
                note: pending.note,
                cameraTransform: pending.cameraTransform,
                now: Date()
            )
        }
        if saved { pendingPhoto = nil }
        return saved
    }

    // MARK: - Selection

    var selected: Selected? {
        guard let selectedID else { return nil }
        if let item = annotations.samplers.first(where: { $0.id == selectedID }) { return .sampler(item) }
        if let item = annotations.hvac.first(where: { $0.id == selectedID }) { return .hvac(item) }
        if let item = annotations.measurements.first(where: { $0.id == selectedID }) { return .measurement(item) }
        if let item = annotations.referencePoints.first(where: { $0.id == selectedID }) { return .referencePoint(item) }
        return nil
    }

    func select(annotationID: UUID?) {
        guard mode == .idle, sheet == nil else { return }
        selectedID = annotationID
    }

    func beginMove() {
        guard let selectedID else { return }
        mode = .moving(selectedID)
        self.selectedID = nil
    }

    /// Spec §25 Rotate: one 15 degree yaw step about world up. Rotating is not a new placement,
    /// so the placement method and tracking quality stay as they were.
    func rotate(steps: Int) async {
        let radians = Float(steps) * AnnotateConstants.rotationStepRadians
        switch selected {
        case .sampler(let sampler):
            await performSave(what: "annotations") {
                try await self.editor.moveSampler(
                    id: sampler.id,
                    to: sampler.transform.rotatedAboutWorldY(radians: radians),
                    placementMethod: sampler.provenance.placementMethod,
                    trackingQuality: sampler.provenance.trackingQualityAtPlacement,
                    now: Date()
                )
            }
        case .hvac(let hvac):
            await performSave(what: "annotations") {
                try await self.editor.moveHVAC(
                    id: hvac.id,
                    to: hvac.transform.rotatedAboutWorldY(radians: radians),
                    placementMethod: hvac.provenance.placementMethod,
                    trackingQuality: hvac.provenance.trackingQualityAtPlacement,
                    now: Date()
                )
            }
        case .measurement, .referencePoint, nil:
            return
        }
    }

    func beginEdit() {
        switch selected {
        case .sampler: sheet = .editSampler
        case .hvac: sheet = .editHVAC
        case .measurement, .referencePoint, nil: return
        }
    }

    func deleteSelected() async {
        guard let selected else { return }
        let deleted = await performSave(what: "annotations") {
            switch selected {
            case .sampler(let item): try await self.editor.deleteSampler(id: item.id)
            case .hvac(let item): try await self.editor.deleteHVAC(id: item.id)
            case .measurement(let item): try await self.editor.deleteMeasurement(id: item.id)
            case .referencePoint(let item): try await self.editor.deleteReferencePoint(id: item.id)
            }
        }
        if deleted { selectedID = nil }
    }

    /// The same two steps as the review's edit sheet: metadata, then a typed position saved as
    /// typed by hand (D8).
    func saveSamplerEdit(id: UUID, values: SamplerFormValues, originalValues: SamplerFormValues, position: ReviewPositionForm) async -> Bool {
        guard let sampler = annotations.samplers.first(where: { $0.id == id }) else { return false }
        return await performSave(what: "annotations") {
            if values != originalValues {
                try await self.editor.updateSampler(id: id, values: values, now: Date())
            }
            if let moved = position.movedTransform(from: sampler.transform) {
                try await self.editor.moveSampler(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: Date())
            }
        }
    }

    func saveHVACEdit(id: UUID, form: ReviewHVACForm, position: ReviewPositionForm) async -> Bool {
        guard let hvac = annotations.hvac.first(where: { $0.id == id }), let updated = form.applied(to: hvac) else { return false }
        return await performSave(what: "annotations") {
            if updated != hvac {
                try await self.editor.updateHVAC(updated, now: Date())
            }
            if let moved = position.movedTransform(from: hvac.transform) {
                try await self.editor.moveHVAC(id: id, to: moved, placementMethod: .manualEntry, trackingQuality: .notAvailable, now: Date())
            }
        }
    }

    private func relocate(id: UUID, to hit: RaycastHit) async {
        if annotations.samplers.contains(where: { $0.id == id }) {
            await performPlacementSave {
                try await self.editor.relocateSampler(id: id, to: hit.transform, surfaceNormal: hit.normal, trackingQuality: hit.trackingQuality, now: Date())
            }
        } else if annotations.hvac.contains(where: { $0.id == id }) {
            guard let placement = ManualHVACPlacement.make(position: hit.position, normal: hit.normal) else {
                message = PlacementError.invalidTransform.errorDescription
                return
            }
            await performPlacementSave {
                try await self.editor.relocateHVAC(id: id, to: placement.transform, surfaceNormal: placement.surfaceNormal, trackingQuality: hit.trackingQuality, now: Date())
            }
        }
        selectedID = id
    }

    // MARK: - Save plumbing

    /// Rule 4: a position measured a moment ago is stored only if placing is still allowed in
    /// this room right now. Otherwise nothing is stored and the reason is shown.
    @discardableResult
    private func performPlacementSave(_ body: @escaping () async throws -> Void) async -> Bool {
        guard isRoomActive, sessionManager.isPlacementAllowed else {
            message = (placementStatusMessage ?? PlacementError.trackingTooPoor.errorDescription ?? "")
                + "\n\nNothing was saved."
            refreshPlacementAllowed()
            return false
        }
        return await performSave(what: "annotations", body)
    }

    @discardableResult
    private func performSave(what: String, _ body: @escaping () async throws -> Void) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        var succeeded = true
        do {
            try await body()
        } catch {
            succeeded = false
            AppLog.persistence.error("Annotation save failed: \(error.localizedDescription, privacy: .public)")
            message = "The change could not be saved: \(error.localizedDescription) The room is still saved as it was. Try again."
        }
        environment.diagnostics.recordSave(succeeded: succeeded, what: what)
        annotations = await editor.current
        markerRevision += 1
        return succeeded
    }

    private func reload() async {
        do {
            annotations = try await editor.load()
        } catch {
            message = "The saved annotations could not be read: \(error.localizedDescription) Close and try again."
        }
        markerRevision += 1
    }
}
