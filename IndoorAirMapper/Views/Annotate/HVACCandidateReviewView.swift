import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Review of the HVAC candidates found automatically (spec §34 to §36, §139).
///
/// Advisory only: every candidate needs a person to confirm it, and adding a feature by hand is
/// always offered. The screen never places anything in AR itself. "Add a Vent" (in the list and in the empty state)
/// calls `onAddManually` when the presenting screen supplies one (AnnotateView starts its manual placement in the
/// camera view). Task 103 (the owner: "the add a vent button in the possible vents screen should redirect to the review
/// in 3D page"): without one (Possible Vents opened from the room screen) it opens Review in 3D for the room, already
/// placing a vent. Until build 97 it only showed the "Add a Vent by Hand" message, which read as an error.
struct HVACCandidateReviewView: View {
    let projectID: UUID
    let roomID: UUID
    private let editor: AnnotationEditor?
    private let onAddManually: (() -> Void)?
    /// Set by the live AR screen: the text to show when a confirm must be refused now (the
    /// frame is not verified). Nil elsewhere, where the stored alignment document decides.
    private let confirmGate: CandidateConfirmGate?

    @Environment(AppEnvironment.self) private var environment
    // Optional: the camera screen shows this one in its own sheet, which always passes `onAddManually`.
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.dismiss) private var dismiss
    @State private var model: HVACCandidateReviewModel?
    @State private var confirmTarget: HVACCandidateConfirmTarget?
    @State private var enlargedPicture: HVACCandidatePicture?
    @State private var roomTarget: HVACCandidateRoomTarget?
    @State private var showsLessLikely = false
    @State private var showsDismissed = false

    init(projectID: UUID, roomID: UUID) {
        self.init(projectID: projectID, roomID: roomID, editor: nil, onAddManually: nil)
    }

    /// `editor`: pass the AnnotationEditor of a screen open for the same room at the same time.
    init(projectID: UUID, roomID: UUID, editor: AnnotationEditor?, onAddManually: (() -> Void)?, confirmGate: CandidateConfirmGate? = nil) {
        self.projectID = projectID
        self.roomID = roomID
        self.editor = editor
        self.onAddManually = onAddManually
        self.confirmGate = confirmGate
    }

    var body: some View {
        content
            // Design A (review D, I1): the count is in the title, not in a box of its own.
            .navigationTitle(model?.list.headline ?? HVACCandidateText.title)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("hvacReview.closeButton")
                }
            }
            .task {
                guard model == nil else { return }
                let newModel = HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment, editor: editor, confirmGate: confirmGate)
                model = newModel
                await newModel.load()
            }
            // Every sheet reads only the item it was given, never optional state of this view,
            // which can be cleared while the sheet is still on screen (lesson of 2026-09-27).
            // Task b110: on iOS 27.2 the list's alert read the sheet's error before `onDismiss` cleared it, so after a
            // failed save and Cancel "Change Not Saved" showed a second time. The binding clears it as the sheet closes.
            .sheet(item: closingClearsTheError($confirmTarget), onDismiss: { model?.errorMessage = nil }) { target in
                HVACCandidateConfirmSheet(
                    row: target.row,
                    isSaving: target.review.savingCandidateID != nil,
                    errorMessage: target.review.errorMessage,
                    suggestionState: target.review.suggestionState(for: target.row.id),
                    picture: target.review.pictures[target.row.id],
                    onSave: { type, answer, direction, shown in
                        target.review.errorMessage = nil
                        Task {
                            if await target.review.confirm(target.row, type: type, airAnswer: answer, direction: direction, shownSuggestion: shown) {
                                confirmTarget = nil
                            }
                        }
                    },
                    onReject: {
                        target.review.errorMessage = nil
                        Task {
                            if await target.review.reject(target.row) {
                                confirmTarget = nil
                            }
                        }
                    }
                )
                .task(id: target.row.id) { await target.review.loadSuggestion(for: target.row) }
            }
            .sheet(item: $enlargedPicture) { picture in
                HVACCandidatePictureSheet(picture: picture)
            }
            .fullScreenCover(item: closingClearsTheError($roomTarget), onDismiss: { model?.errorMessage = nil }) { target in
                HVACCandidateRoomView(target: target)
            }
            .alert(HVACCandidateText.errorTitle, isPresented: errorBinding) {
                Button("OK") { model?.errorMessage = nil }
            } message: {
                Text(model?.errorMessage ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if let model, model.state != .loading {
            List {
                if model.alignmentWarningIsShown {
                    Section {
                        // What the user should know before they confirm: a calm line (task 39).
                        Text(HVACCandidateText.alignmentWarning)
                            .accessibilityIdentifier("hvacReview.alignmentWarning")
                            .plainLine()
                    }
                }
                if model.state == .failed {
                    Section {
                        Text(HVACCandidateText.loadFailedMessage)
                            .accessibilityIdentifier("hvacReview.loadError")
                            .plainLine()
                    }
                } else {
                    if let detectionError = model.detectionError {
                        Section {
                            Text(detectionError)
                                .foregroundStyle(.secondary)
                                .plainLine()
                        }
                    }
                    let group = model.markedGroup
                    if !group.marked.isEmpty {
                        markedSection(group.marked, model)
                    }
                    if model.list.isEmpty {
                        emptyState(model)
                    } else {
                        candidateSections(group.rest, model)
                    }
                    if model.list.hasDismissedGroup {
                        dismissedSection(model)
                    }
                }
                // The empty state has its own Add a Vent: one button, not two of the same words.
                if model.state == .failed || !model.list.isEmpty {
                    Section {
                        Button(HVACCandidateText.addMissedFeature, systemImage: "plus") { addManually() }
                            // Review of task 103 (minor 8): Add a Vent replaces this screen with Review in 3D, which
                            // loads the room's vents itself, so it waits until a Vent or Not a Vent answer is saved.
                            .disabled(model.savingCandidateID != nil)
                            .accessibilityIdentifier("hvacReview.addMissedFeatureButton")
                    }
                }
            }
        } else {
            ProgressView()
        }
    }

    /// Spec §139: a normal state, not an error. The words on the background, only the button in white.
    @ViewBuilder
    private func emptyState(_ model: HVACCandidateReviewModel) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(HVACCandidateText.emptyTitle).font(.headline)
                Text(HVACCandidateText.emptyMessage)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hvacReview.emptyState")
            .plainLine()
        }
        Section {
            Button(HVACCandidateText.addFeature) { addManually() }
                // Review of task 103 (minor 8): not while an answer is still being saved, as above.
                .disabled(model.savingCandidateID != nil)
                .accessibilityIdentifier("hvacReview.addFeatureButton")
        }
    }

    /// Task 66: what was tapped during the scan, at the top. Task b85 (ruling 2): such a vent is
    /// kept as it was, with no question; the model saves it as soon as the room allows placing,
    /// so the group shows only while it waits (or for the moment of the save): the picture and
    /// where and how big.
    private func markedSection(_ rows: [HVACCandidateRow], _ model: HVACCandidateReviewModel) -> some View {
        Section {
            ForEach(rows) { row in
                HStack(alignment: .center, spacing: 12) {
                    if let picture = model.pictures[row.id] {
                        Button { enlargedPicture = picture } label: {
                            HVACCandidatePictureView(picture: picture, width: HVACCandidateRowView.thumbnailWidth)
                        }
                        .buttonStyle(.plain)
                    } else {
                        HVACCandidatePicturePlaceholder(width: HVACCandidateRowView.thumbnailWidth)
                    }
                    Text(row.placeAndSizeText)
                        .font(.headline)
                        .accessibilityIdentifier("hvacReview.markedPlace.\(row.number)")
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(HVACScanMarks.groupTitle(count: rows.count))
                .font(.headline)
                .foregroundStyle(.primary)
                .textCase(nil)
                .accessibilityIdentifier("hvacReview.marked")
        } footer: {
            // Task b120: while placing waits for a flagged scan, say how the wait ends.
            if model.confirmIsBlocked, let note = HVACScanMarks.waitingNote(count: rows.count) {
                Text(note)
                    .accessibilityIdentifier("hvacReview.markedWaiting")
            }
        }
    }

    @ViewBuilder
    private func candidateSections(_ list: HVACCandidateList, _ model: HVACCandidateReviewModel) -> some View {
        if !list.likely.isEmpty {
            Section {
                ForEach(list.likely) { row in
                    rowView(row, model)
                }
            }
        }
        if !list.lessLikely.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $showsLessLikely) {
                    ForEach(list.lessLikely) { row in
                        rowView(row, model)
                    }
                } label: {
                    // On the label: on the group it would name every row inside it too.
                    Text(HVACCandidateText.othersTitle(count: list.lessLikely.count))
                        .accessibilityIdentifier("hvacReview.lessLikely")
                }
            }
        }
    }

    /// Task 58: what the X dismissed during the scan, folded at the bottom, closed at first.
    private func dismissedSection(_ model: HVACCandidateReviewModel) -> some View {
        Section {
            DisclosureGroup(isExpanded: $showsDismissed) {
                ForEach(model.list.dismissed) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.placeAndSizeText)
                            .font(.headline)
                            .accessibilityIdentifier("hvacReview.dismissedPlace.\(row.number)")
                        Button {
                            Task { await model.bringBackDismissed(row) }
                        } label: {
                            Label(HVACAnswerText.bringBack, systemImage: "arrow.uturn.backward")
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .foregroundStyle(HVACCandidateRowView.greyButtonLabel)
                        .disabled(model.savingCandidateID != nil)
                        .padding(.top, 4)
                        .accessibilityIdentifier("hvacReview.bringBackDismissed.\(row.number)")
                    }
                    .padding(.vertical, 4)
                }
            } label: {
                // On the label: on the group it would name every row inside it too.
                Text("\(HVACCandidateText.dismissedSection) (\(model.list.dismissed.count))")
                    .accessibilityIdentifier("hvacReview.dismissed")
            }
        }
    }

    private func rowView(_ row: HVACCandidateRow, _ model: HVACCandidateReviewModel) -> some View {
        HVACCandidateRowView(
            row: row,
            model: model,
            picture: model.pictures[row.id],
            onConfirm: { confirmTarget = HVACCandidateConfirmTarget(row: row, review: model) },
            onShowPicture: { enlargedPicture = $0 },
            onShowInRoom: { roomTarget = HVACCandidateRoomTarget(candidateID: row.id, review: model) }
        )
    }

    private func addManually() {
        if let onAddManually {
            onAddManually()
            return
        }
        // Possible Vents is on the main stack, over the room screen: it gives way to Review in 3D, so Back from there
        // leads to the room screen.
        let route = AppRoute.reviewAddingVent(projectID: projectID, roomID: roomID)
        guard let router else {
            AppLog.record("hvac", "add a vent from possible vents found no screen stack room=\(roomID.uuidString)")
            return
        }
        if router.path.last == .hvacCandidates(projectID: projectID, roomID: roomID) {
            router.path[router.path.count - 1] = route
        } else {
            router.path.append(route)
        }
    }

    /// Task b110: a sheet or cover that shows its own error takes the error with it when it closes, in the same change
    /// that closes it, so the alert below never sees an error that was already shown in the sheet.
    private func closingClearsTheError<Item>(_ item: Binding<Item?>) -> Binding<Item?> {
        Binding(
            get: { item.wrappedValue },
            set: { newValue in
                if newValue == nil, item.wrappedValue != nil { model?.errorMessage = nil }
                item.wrappedValue = newValue
            }
        )
    }

    /// While the confirm sheet is open its own error text is shown instead: an alert on this view
    /// would sit behind the sheet and never appear.
    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model?.errorMessage != nil && confirmTarget == nil && roomTarget == nil },
            set: { if !$0 { model?.errorMessage = nil } }
        )
    }
}

/// One vent found: its picture and number, where, how big, and the decisions (spec §34, Task 18).
/// Design A (review D, rank 1): no word of confidence; the buttons say Vent and Not a Vent.
struct HVACCandidateRowView: View {
    static let thumbnailWidth: CGFloat = 120

    let row: HVACCandidateRow
    let model: HVACCandidateReviewModel
    let picture: HVACCandidatePicture?
    let onConfirm: () -> Void
    let onShowPicture: (HVACCandidatePicture) -> Void
    let onShowInRoom: () -> Void
    /// Task b113, fix round 1: the label color of the grey buttons (Not a Vent, Show in Room, Bring Back). The app's
    /// teal in light mode, as before; in dark mode a lighter teal, since the app's teal on the dark grey button read at
    /// about 2 to 1. This one is 5 to 1 or better on the dark grey of the button. A label color and not a tint: a
    /// tint would color the grey of the button too.
    static let greyButtonLabel = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.42, green: 0.84, blue: 0.87, alpha: 1)
            : UIColor(named: "AccentColor") ?? .systemTeal
    })

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// On an iPhone the row is too narrow for three buttons side by side. Not the size class: Possible Vents is a
    /// sheet on the iPad, which is compact too, and there the three fit in a line.
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    /// Task b113, fix round 1: with large text on an iPhone the picture goes above the words, so the words and the
    /// buttons have the whole width of the row instead of what is left beside the picture.
    private var picturesAbove: Bool { isPhone && dynamicTypeSize >= .xxLarge }

    var body: some View {
        let layout = picturesAbove
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            ZStack(alignment: .topLeading) {
                if let picture {
                    Button { onShowPicture(picture) } label: {
                        HVACCandidatePictureView(picture: picture, width: Self.thumbnailWidth)
                            .overlay { if row.rejectedBefore != nil { NotAVentCross(number: row.number) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hvacReview.picture.\(row.number)")
                } else {
                    HVACCandidatePicturePlaceholder(width: Self.thumbnailWidth)
                        .overlay { if row.rejectedBefore != nil { NotAVentCross(number: row.number) } }
                }
                Text("\(row.number)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.black)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(Circle().fill(Color.yellow))
                    .padding(4)
                    .accessibilityLabel(HVACCandidateText.candidateTitle(row.number))
                    .accessibilityIdentifier("hvacReview.number.\(row.number)")
            }
            VStack(alignment: .leading, spacing: 6) {
                // Where and how big; "Rejected before" under it for such a row.
                Text(row.placeAndSizeText)
                    .font(.headline)
                    .accessibilityIdentifier("hvacReview.place.\(row.number)")
                if let note = row.secondLineText {
                    Text(note)
                        .detailLine()
                        .accessibilityIdentifier("hvacReview.note.\(row.number)")
                }
                // Task b106: the buttons in one line on an iPad, one under the other on an iPhone, where a line of
                // three squeezed each word to a letter per line. Task b113, fix round 1: on an iPad too they go one
                // under the other when the line does not fit (large text), so no button is squeezed into a wrap.
                Group {
                    if isPhone {
                        VStack(alignment: .leading, spacing: 8) { decisionButtons }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .center, spacing: 8) { decisionButtons.fixedSize() }
                            VStack(alignment: .leading, spacing: 8) { decisionButtons }
                        }
                    }
                }
                // A button's words wrap only between words, onto two lines at most.
                .lineLimit(2)
                .controlSize(.regular)
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
    }

    /// Bring Back and Show in Room for a row rejected before; Vent, Not a Vent and Show in Room for the others.
    @ViewBuilder
    private var decisionButtons: some View {
        if row.rejectedBefore != nil {
            Button {
                Task { await model.bringBack(row) }
            } label: {
                Label(HVACAnswerText.bringBack, systemImage: "arrow.uturn.backward")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.bordered)
            .foregroundStyle(Self.greyButtonLabel)
            .disabled(model.savingCandidateID != nil)
            .accessibilityIdentifier("hvacReview.bringBack.\(row.number)")
        } else {
            Button(HVACCandidateText.ventButton, action: onConfirm)
                .buttonStyle(.borderedProminent)
                .disabled(model.confirmIsBlocked || model.savingCandidateID != nil)
                .accessibilityIdentifier("hvacReview.confirm.\(row.id.uuidString)")
            // Task b80 (item 24): a normal answer that can be brought back, so not red.
            Button(HVACCandidateText.notAVentButton) {
                Task { await model.reject(row) }
            }
            .buttonStyle(.bordered)
            .foregroundStyle(Self.greyButtonLabel)
            .disabled(model.savingCandidateID != nil)
            .accessibilityIdentifier("hvacReview.reject.\(row.id.uuidString)")
        }
        Button(action: onShowInRoom) {
            Label(HVACCandidateText.showInRoom, systemImage: "cube")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .foregroundStyle(Self.greyButtonLabel)
        .accessibilityIdentifier("hvacReview.showInRoom.\(row.number)")
    }
}

/// Task b119: the picture of a candidate answered Not a Vent, crossed out, so the answer is plain to see.
struct NotAVentCross: View {
    let number: Int

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            Image(systemName: "xmark")
                .font(.system(size: 52, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(HVACCandidateText.notAVentButton)
        .accessibilityIdentifier("hvacReview.notAVentCross.\(number)")
    }
}
