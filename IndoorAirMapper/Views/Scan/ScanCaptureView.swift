import SwiftUI
import UIKit

/// The live capture with its top bar and hint (spec §13), and the processing state that follows.
struct ScanCaptureView: View {
    static let hint = "Scan walls, ceiling, doors, windows"
    static let processingText = "Processing room scan..."

    let captureView: UIView?
    let isProcessing: Bool
    let trackingMessage: String?
    let onCancel: () -> Void
    let onFinish: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let captureView {
                RoomPlanView(captureView: captureView)
                    .ignoresSafeArea()
            }
            VStack(spacing: 12) {
                topBar
                if let trackingMessage {
                    banner(trackingMessage)
                        .accessibilityIdentifier("scan.trackingMessage")
                }
                Spacer()
                if isProcessing {
                    processingIndicator
                } else {
                    banner(Self.hint)
                        .accessibilityIdentifier("scan.hint")
                }
            }
            .padding()
        }
    }

    private var topBar: some View {
        HStack {
            // Cancel promises that the room stays unchanged, which is no longer true once the
            // finished scan is being saved.
            Button("Cancel", role: .cancel, action: onCancel)
                .disabled(isProcessing)
                .accessibilityIdentifier("scan.cancelButton")
            Spacer()
            Button("Finish Room", action: onFinish)
                .fontWeight(.semibold)
                .disabled(isProcessing)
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
        trackingMessage: nil,
        onCancel: {},
        onFinish: {}
    )
}
