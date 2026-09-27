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
                createdModel = makeModel()
            }
        }
        .onAppear { setScreenStaysAwake(true) }
        .onDisappear { setScreenStaysAwake(false) }
        .fullScreenCover(isPresented: $isShowingAnnotation, onDismiss: { dismiss() }) {
            AnnotateView(projectID: projectID, roomID: roomID)
        }
    }

    @ViewBuilder
    private func content(for model: ScanFlowModel) -> some View {
        switch model.phase {
        case .guidance:
            ScanGuidanceView(
                onStart: { Task { await model.start() } },
                onCancel: { dismiss() }
            )
        case .capturing, .processing:
            ScanCaptureView(
                captureView: model.captureView,
                isProcessing: model.phase == .processing,
                trackingMessage: environment.arSessionManager.trackingMessage,
                onCancel: {
                    model.cancel()
                    dismiss()
                },
                onFinish: { model.finish() }
            )
        case .complete(let completion):
            ScanCompleteView(
                warnings: completion.warnings,
                searchesForHVAC: model.searchesForHVAC,
                onContinue: { isShowingAnnotation = true },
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

    private func makeModel() -> ScanFlowModel {
        ScanFlowModel(
            projectID: projectID,
            roomID: roomID,
            store: environment.projectStore,
            sessionManager: environment.arSessionManager,
            hvacPipeline: environment.hvacPipeline,
            searchesForHVAC: environment.featureFlags.automaticHVACDetection,
            captureService: ScanFlowModel.makeCaptureService(
                isLiDARSupported: environment.isLiDARSupported,
                launchArguments: ProcessInfo.processInfo.arguments,
                sessionManager: environment.arSessionManager
            )
        )
    }

    /// Nobody touches the screen while walking around a room. Without this the iPad would dim and
    /// lock in the middle of a scan, which interrupts the AR session.
    private func setScreenStaysAwake(_ staysAwake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = staysAwake
    }
}
