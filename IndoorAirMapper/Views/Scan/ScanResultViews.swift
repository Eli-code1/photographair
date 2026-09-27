import IndoorAirMapperCore
import SwiftUI

/// Shown after a scan was saved (spec §18).
struct ScanCompleteView: View {
    static let title = "Room scan complete"
    static let geometryText = "Room geometry captured."
    static let hvacSearchText = "Searching for possible HVAC features..."

    let warnings: [String]
    /// Verdict of the check that the room model lines up with the camera view, nil when it was not checked.
    let alignment: ScanAlignmentVerdict?
    /// The search line is shown only while automatic HVAC detection is switched on, so the screen never claims a search that is not happening.
    let searchesForHVAC: Bool
    let onContinue: () -> Void
    /// Chosen on a scan whose room model may not line up. Recorded with the room.
    let onContinueAnyway: () -> Void
    let onScanAgain: () -> Void
    let onClose: () -> Void

    private var isSuspect: Bool {
        alignment == .suspect
    }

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
            if isSuspect {
                warningBox(ScanFlowModel.alignmentSuspectMessage)
                    .accessibilityIdentifier("scan.alignmentWarning")
            } else if alignment == .insufficientData {
                Text(ScanFlowModel.alignmentUnknownNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("scan.alignmentNote")
            }
            VStack(spacing: 12) {
                if isSuspect {
                    Button("Scan Again", action: onScanAgain)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("scan.scanAgainButton")
                    Button("Continue Anyway", action: onContinueAnyway)
                        .accessibilityIdentifier("scan.continueAnywayButton")
                } else {
                    Button("Continue to Annotation", action: onContinue)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("scan.continueButton")
                }
                Button("Close", action: onClose)
                    .accessibilityIdentifier("scan.completeCloseButton")
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: 520)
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
    ScanCompleteView(warnings: [], alignment: .aligned, searchesForHVAC: true, onContinue: {}, onContinueAnyway: {}, onScanAgain: {}, onClose: {})
}

#Preview("Room model may not line up") {
    ScanCompleteView(warnings: [], alignment: .suspect, searchesForHVAC: false, onContinue: {}, onContinueAnyway: {}, onScanAgain: {}, onClose: {})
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
