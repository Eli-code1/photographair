import IndoorAirMapperCore
import SwiftUI

/// Full screen room scan: guidance, RoomPlan capture, processing, and the result (spec §12 to §18).
struct ScanFlowView: View {
    private let projectID: UUID
    private let roomID: UUID
    private let providedModel: ScanFlowModel?
    /// Task 139: told the room the flow ended in right before it closes (`ScanFlowModel.landingRoomID`), so the screen
    /// under it shows the new room after "Scan as New Room".
    private let onLanding: ((UUID) -> Void)?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var createdModel: ScanFlowModel?
    @State private var isShowingAnnotation = false
    /// Task 37: candidates outlined and marked during the scan.
    @State private var highlights: ScanVentHighlights?
    @State private var keptClearOfBadges: [CGRect] = []
    /// Task b114: the room's pictures that wait for a check, counted when the scan-finished screen shows.
    @State private var picturesWaiting = 0
    /// Task 111: the camera screen that places the CO2 sensor in the scan's own session, opened from the Room Scanned
    /// screen; whether the room has a green spot for it; and whether Place Here saved the spot.
    @State private var isPlacingCO2Sensor = false
    @State private var co2HasGreenSpot = false
    @State private var co2SpotIsSaved = false

    init(projectID: UUID, roomID: UUID, onLanding: ((UUID) -> Void)? = nil) {
        self.init(projectID: projectID, roomID: roomID, model: nil, onLanding: onLanding)
    }

    /// Lets the caller keep a reference to the model, so the device self test can drive the
    /// same flow the buttons drive.
    init(projectID: UUID, roomID: UUID, model: ScanFlowModel?, onLanding: ((UUID) -> Void)? = nil) {
        self.projectID = projectID
        self.roomID = roomID
        providedModel = model
        self.onLanding = onLanding
    }

    private var model: ScanFlowModel? {
        providedModel ?? createdModel
    }

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if let model {
                content(for: model)
                    #if DEBUG && targetEnvironment(simulator)
                    .onChange(of: model.replayRequestsCancel) { _, requested in
                        if requested, model.phase == .capturing { leave(model) }
                    }
                    #endif
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil {
                createdModel = ScanFlowModel(projectID: projectID, roomID: roomID, environment: environment)
            }
            if highlights == nil, let model {
                highlights = ScanVentHighlights(
                    sessionManager: environment.arSessionManager, pipeline: environment.hvacPipeline, store: environment.projectStore, projectID: projectID,
                    roomID: { model.roomID }, captureEnd: { model.phase.outlineCaptureEnd }
                )
            }
            await model?.prepare()
        }
        .fullScreenCover(isPresented: $isShowingAnnotation, onDismiss: { close(model) }) {
            // The model's room, not the one the flow was opened for: they differ after "Scan as New Room".
            AnnotateView(projectID: projectID, roomID: model?.roomID ?? roomID)
        }
    }

    private func savesPictures(_ model: ScanFlowModel) -> Bool {
        ScanPrivacyNote.appliesToScan(savesScanPictures: model.savesDatasetFrames, searchesForVents: model.searchesForHVAC)
    }

    @ViewBuilder
    private func content(for model: ScanFlowModel) -> some View {
        switch model.phase {
        case .preparing:
            ProgressView()
        case .rescanBlocked:
            ScanRescanBlockedView(
                onScanAsNewRoom: { Task { await model.scanAsNewRoom() } },
                onCancel: { leave(model) }
            )
        case .guidance:
            ScanGuidanceView(
                // Task 91: and that the vents tapped in the scan being replaced are renewed with it.
                note: ScanRules.guidanceNote(replacesExistingScan: model.replacesExistingScan, ventsRenewed: model.ventsToRenew),
                showsPrivacyNote: savesPictures(model),
                onStart: { Task { await model.start() } },
                onCancel: { leave(model) }
            )
        case .starting, .capturing, .processing:
            ZStack {
                ScanCaptureView(
                    captureView: model.captureView,
                    isProcessing: model.phase == .processing,
                    isFinishAllowed: { model.isFinishAllowed(at: $0) },
                    trackingMessage: environment.arSessionManager.trackingMessage,
                    warning: { model.captureWarning(at: $0) },
                    warningIsUrgent: { model.captureWarningIsUrgent(at: $0) },
                    finishHint: { model.finishHint(at: $0) },
                    finishQuestion: { model.finishQuestion(at: $0) },
                    onFinishQuestion: { model.recordFinishQuestion() },
                    onFinishAnswer: { model.answerFinishQuestion(finishesAnyway: $0) },
                    showsPrivacyNote: savesPictures(model),
                    isStartingCamera: { _ in
                        ScanCameraStart.showsSpinner(isCapturing: model.phase == .starting || model.phase == .capturing, captureHasStarted: model.captureHasStarted)
                    },
                    onCancel: { leave(model) },
                    onFinish: { model.finish() },
                    // Task 115: taps again and again where no outline is can bring up a vent there.
                    onCameraTap: { point in highlights?.tapOffOutline(atGlobal: point) },
                    // Review 1 of task 141, I2: only while the outlines show, as the layer under them shows.
                    onLookForAVent: model.phase == .capturing && model.searchesForHVAC && environment.featureFlags.scanVentHighlights && highlights != nil
                        ? { highlights?.lookAtTheCenter() } : nil
                )
                // Task 37: what the detection finds is outlined over RoomPlan's view; a tap marks it.
                // Off by default (Settings > Diagnostics) until it is proven on the iPad that the
                // scan keeps working with it: a broken scan costs a room.
                if model.phase == .capturing, model.searchesForHVAC, environment.featureFlags.scanVentHighlights, let highlights {
                    ScanVentHighlightLayer(highlights: highlights, keptClear: keptClearOfBadges)
                }
            }
            // Task 58 fix 1: the bars of the capture screen, so no badge covers them.
            .onPreferenceChange(VentBadgeKeptClearKey.self) { keptClearOfBadges = $0 }
        case .complete(let completion):
            // Task b85: the vent rows can make the screen taller than the iPad; centered when it fits.
            GeometryReader { proxy in
            ScrollView {
            // Task 66: the marks are stored at once. Task b85: the vents confirmed during the scan
            // are kept as they were and the other candidates are offered here.
            ScanCompleteView(
                warnings: completion.warnings,
                verdict: completion.verdict,
                notChecked: completion.alignment?.notChecked,
                alignmentResult: completion.alignment?.result,
                choiceError: completion.choiceError,
                frameIsLost: completion.frameIsLost,
                offersTryAgain: completion.offersTryAgain,
                isCheckingPosition: environment.arSessionManager.isConfirmingPosition,
                weakMapLine: { model.weakMapLine },
                ventsRenewedLine: completion.ventsRenewedLine,
                otherRoomQuestion: completion.otherRoomQuestion,
                renameError: completion.renameError,
                onSameRoom: { model.answerSameRoom() },
                onAnotherRoom: { name in Task { await model.answerAnotherRoom(named: name) } },
                vents: model.searchesForHVAC ? AnyView(ScanCompletionVentsSection(
                    projectID: projectID,
                    roomID: model.roomID,
                    reloadKey: "\(String(describing: completion.verdict)) \(completion.frameIsLost) \(completion.choiceError ?? "")",
                    isCheckingPosition: environment.arSessionManager.isConfirmingPosition,
                    isActive: !isShowingAnnotation && !isPlacingCO2Sensor
                )) : nil,
                picturesWaiting: picturesWaiting,
                co2CanPlaceWithCamera: canPlaceCO2SensorWithCamera(in: model),
                co2HasGreenSpot: co2HasGreenSpot,
                co2SpotIsSaved: co2SpotIsSaved,
                onPlaceCO2Sensor: {
                    AppLog.record("scan", "place the co2 sensor now tapped \(environment.arSessionManager.sessionDescription)")
                    #if DEBUG
                    if CO2ScanEndPlacing.placesAtOnceForUITest {
                        co2SensorPlaced(at: CO2ScanEndPlacing.uiTestSpot, roomID: model.roomID)
                        return
                    }
                    #endif
                    isPlacingCO2Sensor = true
                },
                onCheckPictures: {
                    // The scan closes as with Done, and the room screen opens Check Pictures when it shows.
                    environment.picturesWaiting.askToOpenCheck(roomID: model.roomID)
                    model.closeAfterCompletion()
                    close(model)
                },
                onContinue: { isShowingAnnotation = true },
                onContinueWithChoice: {
                    Task {
                        // Annotation opens only when the choice is in the file.
                        if await model.recordChoiceToContinue() {
                            isShowingAnnotation = true
                        }
                    }
                },
                onScanAgain: {
                    // Review of task 111: the new scan has no spot and its own green.
                    co2SpotIsSaved = false
                    co2HasGreenSpot = false
                    model.scanAgain()
                },
                onTryAgain: { model.startPositionCheck() },
                onClose: {
                    model.closeAfterCompletion()
                    close(model)
                }
            )
            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            .task(id: model.roomID) {
                picturesWaiting = await environment.picturesWaiting.waiting(projectID: projectID, roomID: model.roomID, sendsToLab: environment.syncEngine.sendsToLab)
            }
            // Task 111: whether the room has green for the CO2 sensor, worked out once the screen shows. Review of task
            // 111: keyed on the scan on screen, not the room (Scan Again keeps the room), and whether its spot is saved.
            .task(id: co2ScanKey(model)) {
                co2HasGreenSpot = false
                let roomID = model.roomID
                co2SpotIsSaved = await CO2ScanEndPlacing.spotIsSaved(store: environment.projectStore, projectID: projectID, roomID: roomID)
                co2HasGreenSpot = await CO2ScanEndPlacing.hasGreenSpot(store: environment.projectStore, projectID: projectID, roomID: roomID)
            }
            .fullScreenCover(isPresented: $isPlacingCO2Sensor, onDismiss: { model.cameraScreenClosedBackHere() }) {
                placeCO2SensorScreen(for: model)
            }
            // Task 83: a position to confirm is checked without a tap, once per scan.
            .onAppear { model.startPositionCheckByItselfOnce() }
            }
            .scrollBounceBehavior(.basedOnSize)
            }
        case .failed(let message):
            ScanFailureView(message: message, earlierScanWasKept: model.earlierScanWasKept, onClose: { close(model) })
        case .cancelled:
            // The flow is being dismissed. Nothing is left to show.
            Color.clear
        }
    }

    /// Task 111: the session holds this room on an iPad that can place with the camera (a UI test takes it as so).
    private func canPlaceCO2SensorWithCamera(in model: ScanFlowModel) -> Bool {
        #if DEBUG
        if CO2ScanEndPlacing.isForcedByUITest { return true }
        #endif
        return environment.isLiDARSupported
            && CO2PlacementRules.canPlaceWithCamera(activeRoomID: environment.arSessionManager.activeRoomID, roomID: model.roomID, canComeBack: false)
    }

    /// Task 111: the CO2 page's own placing screen (the guide, Place Here), in the session of this scan. Place Here
    /// saves the spot for the room's next reading; closing comes back here and the session goes on.
    private func placeCO2SensorScreen(for model: ScanFlowModel) -> some View {
        let roomID = model.roomID
        return AnnotateView(projectID: projectID, roomID: roomID, placesCO2Sensor: { position in
            co2SensorPlaced(at: position, roomID: roomID)
        }, cannotPlaceCO2Sensor: {
            AppLog.record("scan", "the co2 sensor couldn't be placed from the completion screen room=\(roomID.uuidString)")
        }, returnsToTheScan: true)
    }

    /// Review of task 111: the scan on the Room Scanned screen, its room and when it was captured.
    private func co2ScanKey(_ model: ScanFlowModel) -> String {
        "\(model.roomID.uuidString) \(model.lastSummary?.geometry.capturedAt.timeIntervalSince1970 ?? 0)"
    }

    /// Task 111: Place Here saved the spot for the room's next reading; the line says so once the file is written, and
    /// sync is told the room changed (review of task 111: the file is written beside the store).
    private func co2SensorPlaced(at position: CodableVector3, roomID: UUID) {
        let store = environment.projectStore
        let syncEngine = environment.syncEngine
        co2SpotIsSaved = true
        Task {
            co2SpotIsSaved = await CO2ScanEndPlacing.saveSpot(position, store: store, projectID: projectID, roomID: roomID,
                                                              roomChanged: { syncEngine.roomChanged() })
        }
    }

    /// Every way out of the flow before the scan is saved goes through the model, so the
    /// session is released when it has to be.
    private func leave(_ model: ScanFlowModel) {
        model.cancel()
        close(model)
    }

    /// Task 139: says which room the flow ended in, then closes it.
    private func close(_ model: ScanFlowModel?) {
        if let model { onLanding?(model.landingRoomID) }
        dismiss()
    }
}
