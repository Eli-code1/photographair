import IndoorAirMapperCore
import SwiftUI

/// Review of the HVAC candidates found automatically (spec §34 to §36, §139).
///
/// Advisory only: every candidate needs a person to confirm it, and adding a feature by hand is
/// always offered. The screen never places anything in AR itself. "Add HVAC Feature" and "Add
/// Missed HVAC Feature" call `onAddManually`, which the presenting screen supplies (AnnotateView
/// starts its manual placement). Without one, the screen says where manual placement lives.
struct HVACCandidateReviewView: View {
    let projectID: UUID
    let roomID: UUID
    private let editor: AnnotationEditor?
    private let onAddManually: (() -> Void)?
    /// Set by the live AR screen: the text to show when a confirm must be refused now (the
    /// frame is not verified). Nil elsewhere, where the stored alignment document decides.
    private let confirmGate: CandidateConfirmGate?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var model: HVACCandidateReviewModel?
    @State private var confirmTarget: HVACCandidateConfirmTarget?
    @State private var enlargedPicture: HVACCandidatePicture?
    @State private var roomTarget: HVACCandidateRoomTarget?
    @State private var showsLessLikely = false
    @State private var showsDismissed = false
    @State private var showsManualNote = false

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
            .sheet(item: $confirmTarget, onDismiss: { model?.errorMessage = nil }) { target in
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
            .fullScreenCover(item: $roomTarget, onDismiss: { model?.errorMessage = nil }) { target in
                HVACCandidateRoomView(target: target)
            }
            .alert(HVACCandidateText.manualNoteTitle, isPresented: $showsManualNote) {
                Button("OK") { dismiss() }
            } message: {
                Text(HVACCandidateText.manualPlacementNote(sessionHoldsRoom: environment.arSessionManager.activeRoomID == roomID))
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
                        // What the user should know before he confirms: a calm line (task 39).
                        Text(HVACCandidateText.alignmentWarning)
                            .font(.callout)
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
                        emptyState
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
    private var emptyState: some View {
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
                .accessibilityIdentifier("hvacReview.addFeatureButton")
        }
    }

    /// Task 66: what was tapped during the scan, at the top. Each row has its picture, where and
    /// how big, and one step: the type question. The answer saves the vent. Design A: an answer
    /// given in the chooser during the scan is already set.
    private func markedSection(_ rows: [HVACCandidateRow], _ model: HVACCandidateReviewModel) -> some View {
        Section {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 10) {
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
                    // Design A: the answer given during the scan is set, one tap on another tile
                    // changes it; without one the suggested tile is preselected. A tap on a tile
                    // saves the vent with that answer, and Vent saves it with the one shown.
                    let shown = model.markedRowState(for: row).shownChoice
                    VentAirQuestion(
                        choice: .constant(shown), likely: nil,
                        identifierPrefix: "hvacReview.marked.\(row.number)", showsMore: false, preselects: false
                    ) { answer in
                        Task { await model.saveMarked(row, answer: answer) }
                    }
                    .disabled(model.confirmIsBlocked || model.savingCandidateID != nil)
                    if let answer = shown.answer {
                        Button(HVACCandidateText.ventButton) {
                            Task { await model.saveMarked(row, answer: answer) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.confirmIsBlocked || model.savingCandidateID != nil)
                        .accessibilityIdentifier("hvacReview.marked.\(row.number).save")
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(HVACScanMarks.groupTitle(count: rows.count))
                .font(.headline)
                .foregroundStyle(.primary)
                .textCase(nil)
                .accessibilityIdentifier("hvacReview.marked")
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
                        Button(HVACAnswerText.bringBack, systemImage: "arrow.uturn.backward") {
                            Task { await model.bringBackDismissed(row) }
                        }
                        .buttonStyle(.bordered)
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
        } else {
            showsManualNote = true
        }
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
private struct HVACCandidateRowView: View {
    static let thumbnailWidth: CGFloat = 120

    let row: HVACCandidateRow
    let model: HVACCandidateReviewModel
    let picture: HVACCandidatePicture?
    let onConfirm: () -> Void
    let onShowPicture: (HVACCandidatePicture) -> Void
    let onShowInRoom: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if let picture {
                    Button { onShowPicture(picture) } label: {
                        HVACCandidatePictureView(picture: picture, width: Self.thumbnailWidth)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hvacReview.picture.\(row.number)")
                } else {
                    HVACCandidatePicturePlaceholder(width: Self.thumbnailWidth)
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
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("hvacReview.note.\(row.number)")
                }
                if row.rejectedBefore != nil {
                    HStack {
                        Button(HVACAnswerText.bringBack, systemImage: "arrow.uturn.backward") {
                            Task { await model.bringBack(row) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.savingCandidateID != nil)
                        .accessibilityIdentifier("hvacReview.bringBack.\(row.number)")
                        Button(HVACCandidateText.showInRoom, systemImage: "cube", action: onShowInRoom)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("hvacReview.showInRoom.\(row.number)")
                    }
                    .padding(.top, 4)
                } else {
                HStack {
                    Button(HVACCandidateText.ventButton, action: onConfirm)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.confirmIsBlocked || model.savingCandidateID != nil)
                        .accessibilityIdentifier("hvacReview.confirm.\(row.id.uuidString)")
                    Button(HVACCandidateText.notAVentButton, role: .destructive) {
                        Task { await model.reject(row) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.savingCandidateID != nil)
                    .accessibilityIdentifier("hvacReview.reject.\(row.id.uuidString)")
                    Button(HVACCandidateText.showInRoom, systemImage: "cube", action: onShowInRoom)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("hvacReview.showInRoom.\(row.number)")
                }
                .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
