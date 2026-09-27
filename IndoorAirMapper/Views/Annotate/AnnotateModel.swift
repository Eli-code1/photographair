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
        /// The three-corner size step for the vent in `pendingHVAC` (spec §38).
        case measuringVentSize(VentCorners)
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
        var values = SamplerFormValues.newPlacement()
    }

    /// Corner A, corner B at the other end of the same edge, then any point C on the opposite
    /// edge. A rejected corner is cleared alone, so the others are kept.
    struct VentCorners: Equatable {
        var points: [SIMD3<Float>?] = [nil, nil, nil]

        var nextIndex: Int? { points.firstIndex { $0 == nil } }

        static let hints = ["Aim at one corner", "Aim at the next corner along the same edge", "Aim at any point on the opposite edge"]
        static let buttonTitles = ["Set Corner", "Set Next Corner", "Set Opposite Edge"]
    }

    struct PendingHVAC {
        var type: HVACType
        var placement: ManualHVACPlacement
        var trackingQuality: TrackingQuality
        /// Set only by the three-corner step. Its pose then replaces `placement.transform`.
        var rectangle: VentRectangle?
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


    let projectID: UUID
    let roomID: UUID
    @ObservationIgnored private let environment: AppEnvironment
    /// Internal, not private, for the extensions in AnnotateModel+Selection.swift.
    @ObservationIgnored let editor: AnnotationEditor
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var hasPrepared = false
    #if DEBUG
    /// Set by the AR view so the device self test can check markers, projections, and taps
    /// through the real view.
    struct DebugHooks {
        /// World transform of each marker root by annotation id.
        var markerWorldTransforms: () -> [UUID: simd_float4x4] = { [:] }
        /// Screen point of a world position (`ARView.project`).
        var screenPoint: (SIMD3<Float>) -> CGPoint? = { _ in nil }
        /// Screen point of a normalized camera image point, through the frame's display transform.
        var screenPointForImagePoint: (CGPoint) -> CGPoint? = { _ in nil }
        /// The same handler the tap gesture calls.
        var tap: (CGPoint) -> Void = { _ in }
    }
    @ObservationIgnored var debugHooks = DebugHooks()
    /// Form harness only (`-annotateFormHarness`, an in-memory store that is thrown away): lets
    /// saves of fake placements through, because the simulator has no AR frame of a room.
    @ObservationIgnored var debugBypassesPlacementCheck = false
    /// Form harness only: shows the lost-frame state so "Try Again" can be exercised.
    var debugWorldFrameLost = false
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

    /// Why placing is not possible or limited now, with the session manager's texts: the lock
    /// or the lost frame, and the spec §137 text whenever tracking is reduced.
    var placementStatusMessages: [String] {
        var messages: [String] = []
        if let block = sessionManager.placementBlockMessage {
            messages.append(block)
        } else if isWorldFrameLost {
            messages.append(ARSessionManager.worldFrameLostMessage)
        }
        if let tracking = sessionManager.trackingMessage { messages.append(tracking) }
        return messages
    }

    var placementStatusMessage: String? {
        let messages = placementStatusMessages
        return messages.isEmpty ? nil : messages.joined(separator: "\n\n")
    }

    private var isWorldFrameLost: Bool {
        #if DEBUG
        if debugWorldFrameLost { return true }
        #endif
        return sessionManager.worldFrameState == .lost
    }

    var offersRetryWorldFrame: Bool {
        #if DEBUG
        if debugWorldFrameLost { return !isPreparing }
        #endif
        return isRoomActive && sessionManager.worldFrameState == .lost && !isPreparing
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
        AppLog.record("annotate", "prepare roomActive=\(isRoomActive) \(sessionManager.sessionDescription)")
        guard isRoomActive else { return }
        resumeCandidateDetection()
        startRefreshing()
        if sessionManager.trackingCondition == .noFrame || sessionManager.worldFrameState == .lost {
            sessionManager.runAnnotationConfiguration()
        }
        if await sessionManager.waitForWorldFrame() {
            await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
            continuableVerdict = await continuableDocument()?.result.verdict
        }
        refreshPlacementAllowed()
        AppLog.record("annotate", "prepared placementAllowed=\(sessionManager.isPlacementAllowed) \(sessionManager.sessionDescription)")
    }

    /// Continues automatic HVAC detection for this room without dropping its candidates.
    /// `start` would mean a new scan and clear them.
    func resumeCandidateDetection() {
        guard environment.featureFlags.automaticHVACDetection, isRoomActive else { return }
        environment.hvacPipeline.resume(projectID: projectID, roomID: roomID)
    }

    /// Leaving the screen switches the camera off. The room keeps its coordinate frame, so
    /// "Annotate in AR" can continue it while the app runs.
    func close() {
        AppLog.record("annotate", "close \(sessionManager.sessionDescription)")
        refreshTask?.cancel()
        refreshTask = nil
        guard isRoomActive else { return }
        environment.hvacPipeline.stop()
        sessionManager.pause()
    }

    /// "Try Again" after the frame of the scan was lost: a new attempt to put it back, then the
    /// alignment gate again (rules 2 and 5).
    func retryWorldFrame() async {
        guard offersRetryWorldFrame else { return }
        #if DEBUG
        debugWorldFrameLost = false
        #endif
        isPreparing = true
        defer { isPreparing = false }
        sessionManager.runAnnotationConfiguration()
        if await sessionManager.waitForWorldFrame() {
            await gate.prepareForPlacement(projectID: projectID, roomID: roomID)
            continuableVerdict = await continuableDocument()?.result.verdict
        }
        refreshPlacementAllowed()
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
        leaveVentSizeStep()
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
        leaveVentSizeStep()
        selectedID = nil
        mode = .placingHVAC(type)
    }

    /// "Add Missed HVAC Feature" on the candidate review (spec §36) closes the review and
    /// starts manual placement here.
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

    /// Choosing another tool during the size step abandons the vent that was being measured.
    private func leaveVentSizeStep() {
        guard case .measuringVentSize = mode else { return }
        pendingHVAC = nil
        mode = .idle
        markerRevision += 1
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

    /// The candidate review gets this model's editor (one editor per room), and may have
    /// confirmed a vent through it, so markers are refreshed from the editor when it closes.
    func sheetDismissed(_ dismissed: Sheet?) async {
        if startsManualHVACAfterSheet {
            startsManualHVACAfterSheet = false
            isChoosingHVACType = true
        }
        if dismissed == .hvacCandidates {
            annotations = await editor.current
            markerRevision += 1
        }
    }

    // MARK: - Placing

    var hint: String? {
        switch mode {
        case .idle: return nil
        case .placingSampler: return samplerAimHint(forSamplerType: lastSamplerType)
        case .placingHVAC(let type): return "Aim at the center of the \(ReviewInspectorFormatter.title(for: type).lowercased()) vent"
        case .measuringVentSize(let corners): return VentCorners.hints[corners.nextIndex ?? 0]
        case .measuring: return measurement.distanceText ?? "Aim at the first point"
        case .placingReferencePoint: return "Aim at a fixed landmark, such as a door frame corner"
        case .moving: return "Aim at the new position"
        }
    }

    /// The type of the sampler placed last, or the lab's usual one: the form that sets the type
    /// only appears after the raycast, so this is the best guess while aiming.
    var lastSamplerType: String {
        annotations.samplers.max { $0.createdAt < $1.createdAt }?.samplerType ?? SamplerFormValidator.defaultSamplerType
    }

    /// Where to aim for a sampler of this type. Task 17 adds `SamplerCatalog.aimHint(forSamplerType:)`
    /// to the package; at merge the controller replaces the one marked line with
    /// `SamplerCatalog.aimHint(forSamplerType: samplerType)`.
    func samplerAimHint(forSamplerType samplerType: String) -> String {
        "Aim at the sampler's air intake." // MERGE: replace with SamplerCatalog.aimHint(forSamplerType: samplerType)
    }

    var placeButtonTitle: String? {
        switch mode {
        case .idle: return nil
        case .placingSampler: return "Place Sampler"
        case .placingHVAC: return "Place"
        case .measuringVentSize(let corners): return VentCorners.buttonTitles[corners.nextIndex ?? 0]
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
        case .measuringVentSize(var corners):
            addVentCorner(hit.position, to: &corners)
        case .measuring:
            if !measurement.setPoint(hit.position, trackingQuality: hit.trackingQuality) {
                message = MeasurementSession.pointsTooCloseMessage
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
        mode = .measuringVentSize(VentCorners())
    }

    /// Checks the three corners against the vent's surface (`VentRectangleFromCorners`). A corner
    /// that is off the surface is cleared alone and the user aims at it again.
    private func addVentCorner(_ point: SIMD3<Float>, to corners: inout VentCorners) {
        guard let index = corners.nextIndex else { return }
        corners.points[index] = point
        let filled = corners.points.compactMap { $0 }
        guard filled.count == 3 else {
            mode = .measuringVentSize(corners)
            return
        }
        guard let pending = pendingHVAC, let normal = pending.placement.surfaceNormal else {
            mode = .idle
            return
        }
        switch VentRectangleFromCorners.rectangle(a: filled[0], b: filled[1], c: filled[2], planePoint: pending.placement.transform.position, planeNormal: normal) {
        case .success(let rectangle):
            pendingHVAC?.rectangle = rectangle
            mode = .idle
            sheet = .hvacForm
        case .failure(let reason):
            message = reason.message
            if let repeated = reason.cornerToRepeat {
                corners.points[repeated] = nil
            } else {
                corners = VentCorners()
            }
            mode = .measuringVentSize(corners)
        }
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
        // The pose is judged by the tracking of this same frame, not by the sampled flag.
        var state = toolbarState
        state.isPlacementAllowed = sessionManager.isPlacementAllowed(tracking: ARSessionStatus.condition(of: frame.camera.trackingState))
        let pose: SpatialTransform? = AnnotateToolbarPolicy.recordsCameraPose(state: state)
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

    // MARK: - Save plumbing

    /// Rule 4: a position measured a moment ago is stored only if placing is still allowed in
    /// this room right now. Otherwise nothing is stored and the reason is shown.
    @discardableResult
    func performPlacementSave(_ body: @escaping () async throws -> Void) async -> Bool {
        #if DEBUG
        if debugBypassesPlacementCheck { return await performSave(what: "annotations", body) }
        #endif
        guard isRoomActive, sessionManager.isPlacementAllowed else {
            message = (placementStatusMessage ?? PlacementError.trackingTooPoor.errorDescription ?? "")
                + "\n\nNothing was saved."
            refreshPlacementAllowed()
            return false
        }
        return await performSave(what: "annotations", body)
    }

    @discardableResult
    func performSave(what: String, _ body: @escaping () async throws -> Void) async -> Bool {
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
}
