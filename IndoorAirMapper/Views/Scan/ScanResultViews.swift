import IndoorAirMapperCore
import SwiftUI

/// Shown after a scan was saved (spec §18).
struct ScanCompleteView: View {
    static let title = "Room scan complete"
    static let geometryText = "Room geometry captured."
    static let hvacSearchText = "Searching for possible HVAC features..."

    let warnings: [String]
    /// Verdict of the check that the room model lines up with the camera view.
    /// Nil when the result could not be saved. Placing is locked then, and only a new scan helps.
    let verdict: ScanAlignmentVerdict?
    /// Why the check did not run, when it did not.
    var notChecked: ScanAlignmentNotCheckedReason?
    /// What the check found, for the text that says what did not match.
    var alignmentResult: ScanAlignmentResult?
    /// Set when the user's choice to continue could not be saved.
    let choiceError: String?
    /// True when the coordinate frame of the scan could not be verified. "Try Again" is offered.
    var frameIsLost = false
    /// False when the position could not be confirmed in several attempts.
    var offersTryAgain = true
    /// True while the AR session of this room is active.
    var sessionIsActive = true
    /// The search line is shown only while automatic HVAC detection is switched on, so the screen never claims a search that is not happening.
    let searchesForHVAC: Bool
    let onContinue: () -> Void
    /// "Continue Anyway" or "Continue". Recorded with the room before annotation opens.
    let onContinueWithChoice: () -> Void
    let onScanAgain: () -> Void
    var onTryAgain: () -> Void = {}
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(Self.title)
                .font(.title.bold())
                .accessibilityIdentifier("scan.completeTitle")
            Text(Self.geometryText)
            if searchesForHVAC {
                Text(Self.hvacSearchText)
                    .foregroundStyle(.secondary)
            }
            ForEach(warnings, id: \.self) { warning in
                warningBox(warning)
                    .accessibilityIdentifier("scan.completeWarning")
            }
            if let alignmentMessage {
                warningBox(alignmentMessage)
                    .accessibilityIdentifier("scan.alignmentWarning")
            }
            if let choiceError {
                warningBox(choiceError)
                    .accessibilityIdentifier("scan.choiceError")
            }
            if frameIsLost {
                if offersTryAgain {
                    Button(SessionLifetimeRules.tryAgainButtonTitle, action: onTryAgain)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("scan.tryAgainButton")
                }
            } else if sessionIsActive {
                // Placing in AR is only possible while this session is active.
                Text(SessionLifetimeRules.placeNowNote)
                    .font(.callout.weight(.medium))
                    .accessibilityIdentifier("scan.placeNowNote")
            }
            buttons
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: 520)
    }

    private var alignmentMessage: String? {
        switch verdict {
        case .aligned:
            return nil
        case .suspect:
            return alignmentResult.flatMap(ScanRules.alignmentMessage(for:)) ?? ScanRules.alignmentSuspectMessage
        case .insufficientData:
            if notChecked == nil, let message = alignmentResult.flatMap(ScanRules.alignmentMessage(for:)) {
                return message
            }
            return ScanRules.alignmentUncheckedMessage(reason: notChecked)
        case nil:
            return ScanRules.alignmentMissingMessage
        }
    }

    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 12) {
            switch verdict {
            case .aligned:
                Button("Continue to Annotation", action: onContinue)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("scan.continueButton")
            case .suspect:
                scanAgainButton
                Button("Continue Anyway", action: onContinueWithChoice)
                    .accessibilityIdentifier("scan.continueAnywayButton")
            case .insufficientData:
                scanAgainButton
                Button("Continue", action: onContinueWithChoice)
                    .accessibilityIdentifier("scan.continueUncheckedButton")
            case nil:
                scanAgainButton
            }
            Button(SessionLifetimeRules.doneButtonTitle, action: onClose)
                .accessibilityIdentifier("scan.completeCloseButton")
        }
    }

    private var scanAgainButton: some View {
        Button("Scan Again", action: onScanAgain)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("scan.scanAgainButton")
    }

    private func warningBox(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .padding()
            .background(.yellow.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Shown instead of the scan when the room already has annotations. A new scan would give the
/// room a new coordinate frame, and the annotations would no longer line up.
struct ScanRescanBlockedView: View {
    let onScanAsNewRoom: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "mappin.slash.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(ScanFlowModel.rescanBlockedMessage)
                .accessibilityIdentifier("scan.rescanBlockedMessage")
            VStack(spacing: 12) {
                Button("Scan as New Room", action: onScanAsNewRoom)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("scan.scanAsNewRoomButton")
                Button("Cancel", role: .cancel, action: onCancel)
                    .accessibilityIdentifier("scan.rescanCancelButton")
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: 520)
    }
}

/// Shown when a scan cannot start or did not produce a room. The message says what happened and
/// what to do next, and Close is the way back.
struct ScanFailureView: View {
    let message: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message)
                .accessibilityIdentifier("scan.errorMessage")
            Button("Close", action: onClose)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("scan.closeButton")
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: 520)
    }
}

#Preview("Complete") {
    ScanCompleteView(warnings: [], verdict: .aligned, choiceError: nil, searchesForHVAC: true, onContinue: {}, onContinueWithChoice: {}, onScanAgain: {}, onClose: {})
}

#Preview("Room model may not line up") {
    ScanCompleteView(warnings: [], verdict: .suspect, choiceError: nil, searchesForHVAC: false, onContinue: {}, onContinueWithChoice: {}, onScanAgain: {}, onClose: {})
}

#Preview("Not checked") {
    ScanCompleteView(warnings: [], verdict: .insufficientData, choiceError: nil, searchesForHVAC: false, onContinue: {}, onContinueWithChoice: {}, onScanAgain: {}, onClose: {})
}

#Preview("Rescan blocked") {
    ScanRescanBlockedView(onScanAsNewRoom: {}, onCancel: {})
}

#Preview("Failure") {
    ScanFailureView(
        message: "Indoor Air Mapper requires a LiDAR-equipped iPad for spatial room scanning.",
        onClose: {}
    )
}
