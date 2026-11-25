import IndoorAirMapperCore
import SwiftUI

/// Full screen room scan: guidance, RoomPlan capture, processing, and the result (spec §12 to §18).
struct ScanFlowView: View {
    private let projectID: UUID
    private let roomID: UUID
    private let providedModel: ScanFlowModel?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var createdModel: ScanFlowModel?
    @State private var isShowingAnnotation = false
    /// Task 37: candidates outlined and marked during the scan.
    @State private var highlights: ScanVentHighlights?
    @State private var keptClearOfBadges: [CGRect] = []
    /// Task b114: the room's pictures that wait for a check, counted when the scan-finished screen shows.
    @State private var picturesWaiting = 0

    init(projectID: UUID, roomID: UUID) {
        self.init(projectID: projectID, roomID: roomID, model: nil)
    }

    /// Lets the caller keep a reference to the model, so the device self test can drive the
    /// same flow the buttons drive.
    init(projectID: UUID, roomID: UUID, model: ScanFlowModel?) {
        self.projectID = projectID
        self.roomID = roomID
        providedModel = model
    }

    private var model: ScanFlowModel? {
        providedModel ?? createdModel
    }

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if let model {
                content(for: model)
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil {
                createdModel = ScanFlowModel(projectID: projectID, roomID: roomID, environment: environment)
            }
            if highlights == nil, let model {
                highlights = ScanVentHighlights(sessionManager: environment.arSessionManager, pipeline: environment.hvacPipeline, store: environment.projectStore, projectID: projectID, roomID: { model.roomID })
            }
            await model?.prepare()
        }
        .fullScreenCover(isPresented: $isShowingAnnotation, onDismiss: { dismiss() }) {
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
                    onFinish: { model.finish() }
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
                foundLine: model.foundLine,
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
                    isActive: !isShowingAnnotation
                )) : nil,
                picturesWaiting: picturesWaiting,
                onCheckPictures: {
                    // The scan closes as with Done, and the room screen opens Check Pictures when it shows.
                    environment.picturesWaiting.askToOpenCheck(roomID: model.roomID)
                    model.closeAfterCompletion()
                    dismiss()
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
                onScanAgain: { model.scanAgain() },
                onTryAgain: { model.startPositionCheck() },
                onClose: {
                    model.closeAfterCompletion()
                    dismiss()
                }
            )
            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            .task(id: model.roomID) {
                picturesWaiting = await environment.picturesWaiting.waiting(projectID: projectID, roomID: model.roomID, sendsToLab: environment.syncEngine.sendsToLab)
            }
            // Task 83: a position to confirm is checked without a tap, once per scan.
            .onAppear { model.startPositionCheckByItselfOnce() }
            }
            .scrollBounceBehavior(.basedOnSize)
            }
        case .failed(let message):
            ScanFailureView(message: message, earlierScanWasKept: model.earlierScanWasKept, onClose: { dismiss() })
        case .cancelled:
            // The flow is being dismissed. Nothing is left to show.
            Color.clear
        }
    }

    /// Every way out of the flow before the scan is saved goes through the model, so the
    /// session is released when it has to be.
    private func leave(_ model: ScanFlowModel) {
        model.cancel()
        dismiss()
    }
}
