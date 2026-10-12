import IndoorAirMapperCore
import SwiftUI

/// Shown after a scan was saved (spec §18).
struct ScanCompleteView: View {
    static let title = ScanRules.completionTitle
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
            // Task 39, point 8: the green check mark and "Room scan complete" are for a scan that
            // can be used as it is. Every other scan has a neutral sign in grey and "Room
            // scanned". No sign is a warning sign (`ScanCompletionSign`).
            Image(systemName: screen.sign.symbolName)
                .font(.system(size: 56))
                .foregroundStyle(screen.sign.isGreen ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            Text(screen.title)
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
            // Task 38: a scan that is fine has no warning.
            // Task 39: a scan with small findings only looks like a scan that is fine. What
            // was found is one plain line each under "More", and "Scan Again" is there too.
            // Task 39, point 7: only what must be acted on looks like a warning. What the check
            // of the scan found is one calm line where the user decides.
            if let headline = notices.headline {
                noticeBox(headline)
                    .accessibilityIdentifier(identifier(of: headline))
            }
            if screen.hasMore {
                // The word and its chevron hug each other and sit centred like the lines above
                // (the owner, 2026-10-11: "More" looked oddly placed on this screen).
                DetailsToggle(title: "More", isOpen: $showsMore, identifier: "scan.moreNotices")
                    .font(.callout.weight(.medium))
                    .fixedSize()
                if showsMore {
                    ForEach(Array(notices.more.enumerated()), id: \.offset) { _, notice in
                        noticeBox(notice)
                            .accessibilityIdentifier(identifier(of: notice))
                    }
                    ForEach(Array(screen.actionsUnderMore.enumerated()), id: \.offset) { _, action in
                        button(for: action)
                            .disabled(isCheckingPosition)
                    }
                }
            }
            if screen.showsPlaceNowNote {
                // Placing in AR is only possible while this session is active. Not shown next
                // to the advice to scan again.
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
        // A question where the user decides: no box and no color (task 39).
        .padding(.vertical, 4)
    }

    /// What the screen says and offers (`ScanCompletionScreen` in the package).
    private var screen: ScanCompletionScreen {
        ScanCompletionScreen.of(
            choiceError: choiceError, verdict: verdict, notChecked: notChecked, result: alignmentResult,
            positionIsConfirmed: !frameIsLost, canCheckPosition: offersTryAgain, warnings: warnings,
            sessionIsActive: sessionIsActive
        )
    }

    private var notices: ScanCompletionNotices { screen.notices }

    private func identifier(of notice: ScanCompletionNotice) -> String {
        switch notice.kind {
        case .choiceError: return "scan.choiceError"
        case .alignment: return "scan.alignmentWarning"
        case .warning: return "scan.completeWarning"
        case .note: return "scan.note"
        }
    }

    /// The look goes by the kind of the message (`MessageKind`): a box only for what must be
    /// acted on, one line in the normal text color for what the user should know before he
    /// goes on, a plain grey line for what is for information.
    @ViewBuilder
    private func noticeBox(_ notice: ScanCompletionNotice) -> some View {
        switch notice.messageKind.look {
        case .warning:
            warningBox(notice.text)
        case .calmLine:
            Text(notice.text)
                .font(.callout)
        case .plainDetail:
            Text(notice.text)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// Shown while the position of the iPad in the room is not confirmed. The scan is saved,
    /// and checking the position is the first thing to do, not scanning again.
    @ViewBuilder
    private var positionNotice: some View {
        if isCheckingPosition {
            HStack(spacing: 12) {
                ProgressView()
                Text(ScanRules.completionMessageWhileCheckingPosition)
            }
            .font(.callout.weight(.medium))
            .accessibilityIdentifier("scan.checkingPosition")
        } else if offersTryAgain {
            warningBox(ScanRules.completionMessageWhilePositionIsNotConfirmed)
                .accessibilityIdentifier("scan.positionNotConfirmed")
        }
    }

    private var actions: [ScanCompletionAction] { screen.actions }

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
            // Going on is possible, as a new room: no color of a warning (task 39).
            Image(systemName: "mappin.slash.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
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
