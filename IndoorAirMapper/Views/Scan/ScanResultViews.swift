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
    /// True while the app compares what the camera sees with the room model.
    var isCheckingPosition = false
    /// "This scan looks different from Porch. Is it the same room?", nil for no question.
    var otherRoomQuestion: String?
    var renameError: String?
    var onSameRoom: () -> Void = {}
    var onAnotherRoom: (String) -> Void = { _ in }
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

    @State private var isAskingForName = false
    @State private var showsMore = false
    @State private var typedName = ""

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
            if let otherRoomQuestion {
                otherRoomBox(otherRoomQuestion)
            }
            if frameIsLost {
                positionNotice
            }
            // Task 35: one headline that says what to do, the other notices under "More".
            if let headline = notices.first {
                warningBox(headline.text)
                    .accessibilityIdentifier(headline.identifier)
            }
            if !CalmFirstView.headlineAndMore(notices.map(\.text)).more.isEmpty {
                DetailsToggle(title: "More", isOpen: $showsMore, identifier: "scan.moreNotices")
                    .font(.callout.weight(.medium))
                    .frame(maxWidth: 320)
                if showsMore {
                    ForEach(Array(notices.dropFirst().enumerated()), id: \.offset) { _, notice in
                        warningBox(notice.text)
                            .accessibilityIdentifier(notice.identifier)
                    }
                }
            }
            if !frameIsLost, sessionIsActive {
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
        .alert(RoomResemblance.anotherRoomTitle, isPresented: $isAskingForName) {
            TextField("Room name", text: $typedName)
                .accessibilityIdentifier("scan.otherRoomNameField")
            Button("Save") { onAnotherRoom(typedName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Asked after "Scan as New Room" when the scan does not look like the room it was
    /// started from. Both answers keep the scan.
    private func otherRoomBox(_ question: String) -> some View {
        VStack(spacing: 12) {
            Text(question)
                .font(.callout.weight(.medium))
                .accessibilityIdentifier("scan.otherRoomQuestion")
            if let renameError {
                Text(renameError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("scan.renameError")
            }
            HStack(spacing: 12) {
                Button(RoomResemblance.sameRoomTitle, action: onSameRoom)
                    .accessibilityIdentifier("scan.sameRoomButton")
                Button(RoomResemblance.anotherRoomTitle) {
                    typedName = ""
                    isAskingForName = true
                }
                .accessibilityIdentifier("scan.anotherRoomButton")
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    /// The notices in the order of what to do first: a choice that was not saved, the check of
    /// the scan, then the warnings about what the scan captured.
    private var notices: [(text: String, identifier: String)] {
        var list: [(text: String, identifier: String)] = []
        if let choiceError { list.append((choiceError, "scan.choiceError")) }
        // While the position is not confirmed, the check of the scan waits for it.
        if !frameIsLost, let alignmentMessage { list.append((alignmentMessage, "scan.alignmentWarning")) }
        list += warnings.map { ($0, "scan.completeWarning") }
        return list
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

    /// Shown while the position of the iPad in the room is not confirmed. The scan is saved,
    /// and checking the position is the first thing to do, not scanning again.
    @ViewBuilder
    private var positionNotice: some View {
        if isCheckingPosition {
            HStack(spacing: 12) {
                ProgressView()
                Text(WorldFrameTexts.verifyingMessage)
            }
            .font(.callout.weight(.medium))
            .accessibilityIdentifier("scan.checkingPosition")
        } else if offersTryAgain {
            warningBox(ScanRules.completionMessageWhilePositionIsNotConfirmed)
                .accessibilityIdentifier("scan.positionNotConfirmed")
        }
    }

    private var actions: [ScanCompletionAction] {
        ScanRules.completionActions(verdict: verdict, frameIsVerified: !frameIsLost, canCheckPosition: offersTryAgain)
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if index == 0 {
                    button(for: action)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                } else {
                    button(for: action)
                }
            }
            if frameIsLost {
                Text(ScanRules.scanAgainNote(canCheckPosition: offersTryAgain))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("scan.scanAgainNote")
            }
        }
        .disabled(isCheckingPosition)
    }

    private func button(for action: ScanCompletionAction) -> some View {
        Button(action.title) { perform(action) }
            .accessibilityIdentifier(identifier(of: action))
    }

    private func perform(_ action: ScanCompletionAction) {
        switch action {
        case .checkPosition: onTryAgain()
        case .continueToAnnotation: onContinue()
        case .continueAnyway, .continueUnchecked: onContinueWithChoice()
        case .scanAgain: onScanAgain()
        case .done: onClose()
        }
    }

    private func identifier(of action: ScanCompletionAction) -> String {
        switch action {
        case .checkPosition: return "scan.tryAgainButton"
        case .continueToAnnotation: return "scan.continueButton"
        case .continueAnyway: return "scan.continueAnywayButton"
        case .continueUnchecked: return "scan.continueUncheckedButton"
        case .scanAgain: return "scan.scanAgainButton"
        case .done: return "scan.completeCloseButton"
        }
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
        message: "\(AppIdentity.name) requires a LiDAR-equipped iPad for spatial room scanning.",
        onClose: {}
    )
}
