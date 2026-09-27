import SwiftUI
import UIKit

/// The live capture with its top bar and hint (spec §13), and the processing state that follows.
struct ScanCaptureView: View {
    static let hint = "Scan walls, ceiling, doors, windows"
    static let processingText = "Processing room scan..."

    let captureView: UIView?
    let isProcessing: Bool
    /// False until the capture has run for the minimum time, and before it has started.
    let isFinishAllowed: (Date) -> Bool
    let trackingMessage: String?
    /// "Keep scanning: 8 s" while the capture is too short to be finished, nil afterwards.
    let finishHint: (Date) -> String?
    let onCancel: () -> Void
    let onFinish: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let captureView {
                RoomPlanView(captureView: captureView)
                    .ignoresSafeArea()
            }
            // Redrawn every second so the countdown to "Finish Room" moves.
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let keepScanning = isProcessing ? nil : finishHint(timeline.date)
                VStack(spacing: 12) {
                    topBar(isFinishEnabled: !isProcessing && isFinishAllowed(timeline.date))
                    if let trackingMessage {
                        banner(trackingMessage)
                            .accessibilityIdentifier("scan.trackingMessage")
                    }
                    Spacer()
                    if isProcessing {
                        processingIndicator
                    } else {
                        if let keepScanning {
                            banner(keepScanning)
                                .accessibilityIdentifier("scan.keepScanningHint")
                        }
                        banner(Self.hint)
                            .accessibilityIdentifier("scan.hint")
                    }
                }
                .padding()
            }
        }
    }

    private func topBar(isFinishEnabled: Bool) -> some View {
        HStack {
            // Cancel works during the whole capture. It promises that the room stays unchanged,
            // which is no longer true once the finished scan is being saved.
            Button("Cancel", role: .cancel, action: onCancel)
                .disabled(isProcessing)
                .accessibilityIdentifier("scan.cancelButton")
            Spacer()
            Button("Finish Room", action: onFinish)
                .fontWeight(.semibold)
                .disabled(!isFinishEnabled)
                .accessibilityIdentifier("scan.finishButton")
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .background(.clear)
        .tint(.white)
    }

    private var processingIndicator: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.white)
            Text(Self.processingText)
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.black.opacity(0.6), in: Capsule())
        .accessibilityIdentifier("scan.processingIndicator")
    }

    private func banner(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    ScanCaptureView(
        captureView: nil,
        isProcessing: false,
        isFinishAllowed: { _ in false },
        trackingMessage: nil,
        finishHint: { _ in "Keep scanning: 8 s" },
        onCancel: {},
        onFinish: {}
    )
}
