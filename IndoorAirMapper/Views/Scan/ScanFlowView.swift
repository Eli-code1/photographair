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
            await model?.prepare()
        }
        .onAppear { setScreenStaysAwake(true) }
        .onDisappear { setScreenStaysAwake(false) }
        .fullScreenCover(isPresented: $isShowingAnnotation, onDismiss: { dismiss() }) {
            // The model's room, not the one the flow was opened for: they differ after "Scan as New Room".
            AnnotateView(projectID: projectID, roomID: model?.roomID ?? roomID)
        }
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
                note: model.replacesExistingScan ? ScanRules.replacesScanNote : nil,
                onStart: { Task { await model.start() } },
                onCancel: { leave(model) }
            )
        case .starting, .capturing, .processing:
            ScanCaptureView(
                captureView: model.captureView,
                isProcessing: model.phase == .processing,
                isFinishAllowed: { model.isFinishAllowed(at: $0) },
                trackingMessage: environment.arSessionManager.trackingMessage,
                warning: { model.captureWarning(at: $0) },
                finishHint: { model.finishHint(at: $0) },
                onCancel: { leave(model) },
                onFinish: { model.finish() }
            )
        case .complete(let completion):
            ScanCompleteView(
                warnings: completion.warnings,
                verdict: completion.verdict,
                notChecked: completion.alignment?.notChecked,
                alignmentResult: completion.alignment?.result,
                choiceError: completion.choiceError,
                frameIsLost: completion.frameIsLost,
                offersTryAgain: completion.offersTryAgain,
                isCheckingPosition: environment.arSessionManager.isVerifyingFrame,
                otherRoomQuestion: completion.otherRoomQuestion,
                renameError: completion.renameError,
                onSameRoom: { model.answerSameRoom() },
                onAnotherRoom: { name in Task { await model.answerAnotherRoom(named: name) } },
                sessionIsActive: environment.arSessionManager.activeRoomID == model.roomID,
                searchesForHVAC: model.searchesForHVAC,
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
                onTryAgain: { Task { await model.tryAgainToVerifyFrame() } },
                onClose: {
                    model.closeAfterCompletion()
                    dismiss()
                }
            )
        case .failed(let message):
            ScanFailureView(message: message, onClose: { dismiss() })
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

    /// Nobody touches the screen while walking around a room. Without this the iPad would dim and
    /// lock in the middle of a scan, which interrupts the AR session.
    private func setScreenStaysAwake(_ staysAwake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = staysAwake
    }
}
