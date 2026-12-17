import IndoorAirMapperCore
import SwiftUI

/// Shown after a scan was saved (spec §18).
struct ScanCompleteView: View {
    static let title = ScanRules.completionTitle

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
    /// Build 78: the line while the map of the scan is weak, read once a second.
    var weakMapLine: () -> String? = { nil }
    /// Task 91: the vents tapped in the scan this one replaced were renewed with it.
    var ventsRenewedLine: String?
    /// "This scan looks different from Room A. Is it the same room?", nil for no question.
    var otherRoomQuestion: String?
    var renameError: String?
    var onSameRoom: () -> Void = {}
    var onAnotherRoom: (String) -> Void = { _ in }
    /// Task b85: the vent candidates not confirmed during the scan, under the title, while the
    /// automatic search is on (`ScanCompletionVentsSection`). Nil shows nothing: no spinner line.
    var vents: AnyView?
    /// Task b114: pictures of the room that wait for a check (0 shows nothing), and Check Pictures, which closes the
    /// scan and opens the check on the room screen.
    var picturesWaiting = 0
    /// Task 111: "Place the CO2 Sensor Now" under the main button (`CO2ScanEndOffer.shows`), and the line that takes its
    /// place once the spot is saved.
    var co2CanPlaceWithCamera = false
    var co2HasGreenSpot = false
    var co2SpotIsSaved = false
    var onPlaceCO2Sensor: () -> Void = {}
    var onCheckPictures: () -> Void = {}
    let onContinue: () -> Void
    /// "Continue Anyway" or "Continue". Recorded with the room before annotation opens.
    let onContinueWithChoice: () -> Void
    let onScanAgain: () -> Void
    var onTryAgain: () -> Void = {}
    let onClose: () -> Void

    /// The column of the words and buttons, as before task b85.
    static let textWidth: CGFloat = 520
    /// The rows of the vents are wider: a picture and three buttons side by side.
    static let ventsWidth: CGFloat = 680

    @State private var isAskingForName = false
    @State private var showsMore = false
    @State private var typedName = ""

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 24) {
                // Task 39, point 8: the green check mark is for a scan that can be used as it is.
                // Every other scan has a neutral sign in grey. No sign is a warning sign
                // (`ScanCompletionSign`). Design batch B: every saved scan is "Room Scanned".
                Image(systemName: screen.sign.symbolName)
                    .font(.system(size: 56))
                    .foregroundStyle(screen.sign.isGreen ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                Text(screen.title)
                    .font(.title.bold())
                    .accessibilityIdentifier("scan.completeTitle")
                if let ventsRenewedLine {
                    Text(ventsRenewedLine)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("scan.ventsRenewedLine")
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if let line = weakMapLine() {
                        Text(line)
                            .accessibilityIdentifier("scan.weakMapLine")
                    }
                }
                if let otherRoomQuestion {
                    otherRoomBox(otherRoomQuestion)
                }
                if frameIsLost {
                    positionNotice
                }
                // Task 35: one headline that says what to do, the other notices folded.
                // Task 38: a scan that is fine has no warning.
                // Task 39, point 7: only what must be acted on looks like a warning.
                if let headline = notices.headline {
                    noticeBox(headline)
                        .accessibilityIdentifier(identifier(of: headline))
                }
                if let notesTitle = screen.notesTitle {
                    notesFold(notesTitle)
                } else {
                    // Nothing to fold: the buttons that would wait under the notes are shown plainly.
                    ForEach(Array(screen.actionsUnderMore.enumerated()), id: \.offset) { _, action in
                        button(for: action)
                            .disabled(isCheckingPosition)
                    }
                }
            }
            .frame(maxWidth: Self.textWidth)
            // Task b85: the other vent candidates, then Place, usable at any time (ruling 4).
            if let vents {
                vents
                    .frame(maxWidth: Self.ventsWidth)
            }
            // Task b114 (the owner, 2026-11-20: "I forgot to check pictures"): said here, while the person still stands
            // in the room and remembers who was in it. One calm line and, build 92, a small grey outlined button:
            // plainly tappable, and secondary to the buttons under it.
            if picturesWaiting > 0 {
                VStack(spacing: 8) {
                    Text(PictureCheckReminder.scanLine(waiting: picturesWaiting))
                        .accessibilityIdentifier("scan.picturesWaiting")
                    Button(PictureCheckReminder.button, systemImage: "person.crop.rectangle.badge.xmark", action: onCheckPictures)
                        .buttonStyle(.bordered)
                        .disabled(isCheckingPosition)
                        .accessibilityIdentifier("scan.checkPictures")
                }
                .frame(maxWidth: Self.textWidth)
            }
            buttons
                .frame(maxWidth: Self.textWidth)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: Self.ventsWidth + 64)
        // Task 141: VoiceOver hears the check of the iPad's position as it starts and as it ends.
        .announcesStatusLine(spokenPositionLine)
        .alert(RoomResemblance.anotherRoomTitle, isPresented: $isAskingForName) {
            TextField("Room name", text: $typedName)
                .accessibilityIdentifier("scan.otherRoomNameField")
            Button("Save") { onAnotherRoom(typedName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Design batch B: the notes under "2 notes", left aligned with their text (the owner,
    /// 2026-10-11: "More" looked oddly placed). Scan Again of a scan with small findings folds
    /// with them.
    private func notesFold(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailsToggle(title: title, isOpen: $showsMore, identifier: "scan.moreNotices")
                .fontWeight(.medium)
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
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Asked after "Scan as New Room" when the scan does not look like the room it was
    /// started from. Both answers keep the scan.
    private func otherRoomBox(_ question: String) -> some View {
        VStack(spacing: 12) {
            Text(question)
                .fontWeight(.medium)
                .accessibilityIdentifier("scan.otherRoomQuestion")
            if let renameError {
                Text(renameError)
                    .font(.subheadline)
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
            positionIsConfirmed: !frameIsLost, canCheckPosition: offersTryAgain, warnings: warnings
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
    /// acted on, one line in the normal text color for what the user should know before they
    /// goes on, a plain grey line for what is for information.
    @ViewBuilder
    private func noticeBox(_ notice: ScanCompletionNotice) -> some View {
        switch notice.messageKind.look {
        case .warning:
            warningBox(notice.text)
        case .calmLine:
            Text(notice.text)
        case .plainDetail:
            Text(notice.text)
                .detailLine()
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
            .fontWeight(.medium)
            .accessibilityIdentifier("scan.checkingPosition")
        } else if offersTryAgain {
            warningBox(ScanRules.completionMessageWhilePositionIsNotConfirmed)
                .accessibilityIdentifier("scan.positionNotConfirmed")
        }
    }

    private var spokenPositionLine: String? {
        guard frameIsLost else { return nil }
        if isCheckingPosition { return ScanRules.completionMessageWhileCheckingPosition }
        return offersTryAgain ? ScanRules.completionMessageWhilePositionIsNotConfirmed : nil
    }

    private var actions: [ScanCompletionAction] { screen.actions }

    private var buttons: some View {
        VStack(spacing: 12) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if index == 0 {
                    button(for: action)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    co2Offer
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

    /// Task 111: one small calm button right under Place Samplers and Vents, in the tint like Later; once the spot is
    /// saved, one plain line in its place. Review of task 111 (the late button): the green takes a moment to work out,
    /// so the button's place is held, empty, from the moment the screen shows whenever the button could show
    /// (`CO2ScanEndOffer.holdsItsPlace`). Nothing below it moves when it appears, and nothing moves up when the room has
    /// no green, so a tap aimed at Later stays on Later. Empty rather than a greyed button: a button that may never turn
    /// on (a room with no green) would have to vanish again, and an empty gap reads quieter.
    @ViewBuilder
    private var co2Offer: some View {
        if co2SpotIsSaved || showsCO2Offer || holdsCO2OfferPlace {
            ZStack {
                // The button's own size, unseen, out of the way of taps and VoiceOver.
                Button(CO2ScanEndOffer.buttonTitle) {}
                    .hidden()
                    .accessibilityHidden(true)
                if co2SpotIsSaved {
                    Text(CO2ScanEndOffer.placedLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("scan.co2SpotSaved")
                } else if showsCO2Offer {
                    Button(CO2ScanEndOffer.buttonTitle, action: onPlaceCO2Sensor)
                        .accessibilityIdentifier("scan.placeCO2SensorButton")
                }
            }
        }
    }

    /// The screen's actions as the offer reads them.
    private var co2OfferActions: [ScanCompletionAction] {
        #if DEBUG
        // The simulator can't confirm the iPad's place, so Place Samplers and Vents is never the main button there.
        if CO2ScanEndPlacing.isForcedByUITest { return [.continueToAnnotation] }
        #endif
        return actions
    }

    private var showsCO2Offer: Bool {
        CO2ScanEndOffer.shows(actions: co2OfferActions, canPlaceWithCamera: co2CanPlaceWithCamera, hasGreenSpot: co2HasGreenSpot)
    }

    private var holdsCO2OfferPlace: Bool {
        CO2ScanEndOffer.holdsItsPlace(actions: co2OfferActions, canPlaceWithCamera: co2CanPlaceWithCamera)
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
    /// Task b119: said when the room got its earlier scan back.
    var earlierScanWasKept = false
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            // Task b106: warnings never frighten, so a grey mark as the Export screen's failure has, not an
            // orange triangle. The message says what to do.
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .accessibilityIdentifier("scan.errorMessage")
            if earlierScanWasKept {
                Text(ScanRules.earlierScanKeptNote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("scan.earlierScanKept")
            }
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
    ScanCompleteView(warnings: [], verdict: .aligned, choiceError: nil, onContinue: {}, onContinueWithChoice: {}, onScanAgain: {}, onClose: {})
}

#Preview("Room model may not line up") {
    ScanCompleteView(warnings: [], verdict: .suspect, choiceError: nil, onContinue: {}, onContinueWithChoice: {}, onScanAgain: {}, onClose: {})
}

#Preview("Not checked") {
    ScanCompleteView(warnings: [], verdict: .insufficientData, choiceError: nil, onContinue: {}, onContinueWithChoice: {}, onScanAgain: {}, onClose: {})
}

#Preview("Rescan blocked") {
    ScanRescanBlockedView(onScanAsNewRoom: {}, onCancel: {})
}

#Preview("Failure") {
    ScanFailureView(
        message: ScanError.unsupportedDevice.errorDescription ?? "",
        onClose: {}
    )
}
