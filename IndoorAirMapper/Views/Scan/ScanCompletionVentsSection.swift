import IndoorAirMapperCore
import SwiftUI

/// Task b85, ruling 3. The owner (2026-11-06): "instead of a scroller that says looking for vents
/// ... prompt for other vent candidates at that green check white background stage with that vent
/// candidates menu." The scan-finished screen shows the candidates the search found and the person
/// did not confirm during the scan, with the rows and buttons of the Possible Vents list (Vent, Not a
/// Vent, Show in Room) and the same model, so an answer here is an answer there. The vents
/// confirmed during the scan are saved by the model as they were (ruling 2). While the search goes
/// on, the rows fill in as candidates arrive; with none the section is not there at all.
struct ScanCompletionVentsSection: View {
    let projectID: UUID
    let roomID: UUID
    /// Changes when the scan's check of the room changes (Try Again, a new verdict), so the model
    /// reads the room's alignment again: it decides whether Vent can save.
    let reloadKey: String
    /// True while the scan flow compares the camera with the room model: nothing is read then.
    let isCheckingPosition: Bool
    /// False while the camera screen for placing is open over this screen: it has its own editor
    /// of the room, and two editors must never save the same room (spec §94), so nothing here
    /// reads or saves then.
    let isActive: Bool

    @Environment(AppEnvironment.self) private var environment
    @State private var model: HVACCandidateReviewModel?
    @State private var confirmTarget: HVACCandidateConfirmTarget?
    @State private var enlargedPicture: HVACCandidatePicture?
    @State private var roomTarget: HVACCandidateRoomTarget?
    @State private var showsOthers = false

    var body: some View {
        // A view that is always there, even with nothing to show: a modifier on an empty view
        // never runs, and the list would never load.
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            content
        }
            .task(id: "\(reloadKey) \(isCheckingPosition) \(isActive)") {
                // Review 3, N6: a refresh wanted while an answer saved runs only while this screen may refresh.
                model?.refreshAllowed = isActive && !isCheckingPosition
                guard isActive, !isCheckingPosition else { return }
                if let model {
                    await model.load()
                } else {
                    let newModel = HVACCandidateReviewModel(projectID: projectID, roomID: roomID, environment: environment)
                    model = newModel
                    await newModel.load()
                }
            }
            .onDisappear { model?.refreshAllowed = false }
            // The search runs until the room is left: each new candidate is offered as it arrives.
            .onChange(of: environment.hvacPipeline.stableCandidates) { _, _ in
                guard isActive, !isCheckingPosition, let model else { return }
                Task { await model.refreshCandidates() }
            }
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
            .alert(HVACCandidateText.errorTitle, isPresented: errorBinding) {
                Button("OK") { model?.errorMessage = nil }
            } message: {
                Text(model?.errorMessage ?? "")
            }
    }

    /// Task b113: the space between the parts of the section (the Vents Kept row, the Possible Vents
    /// group) and between a heading and its card.
    static let partSpacing: CGFloat = 20
    static let headingSpacing: CGFloat = 8
    /// The inset of the text inside a card; the heading above a card lines up with it.
    static let cardInset: CGFloat = 16

    @ViewBuilder
    private var content: some View {
        if let model, model.state == .loaded,
           let section = ScanCompletionVents.section(list: model.list, marks: model.scanMarks, keptCount: model.keptDuringThisScan) {
            // Task b113 (the owner: "the styling on the vents kept vs the possible vents and others looks
            // weird"): one group in the style of a list of settings. Every part is a light card with its
            // text 16 points in, the heading above its card lines up with that text, and the opener for
            // the others is the last row of the same card, label left and chevron right.
            VStack(alignment: .leading, spacing: Self.partSpacing) {
                // Task b107, ruling 2: the vents kept for this scan, counted above the list, so the list's
                // count is never read as a count of every vent.
                if let kept = section.keptValue {
                    keptRow(kept)
                    // Task b120: the tapped vents that wait for Continue Anyway, said under the count that holds them.
                    if model.confirmIsBlocked, let note = HVACScanMarks.waitingNote(count: model.markedGroup.marked.count) {
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Self.cardInset)
                            .accessibilityIdentifier("scan.ventsWaiting")
                    }
                }
                if let title = section.title {
                    VStack(alignment: .leading, spacing: Self.headingSpacing) {
                        Text(title)
                            .font(.headline)
                            .padding(.horizontal, Self.cardInset)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("scan.vents")
                        candidatesCard(section, model)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Task b107: "Vents Kept" and its number, a value the app counts: a label and value row with no
    /// chevron, on the same light card as the rows under it.
    private func keptRow(_ value: String) -> some View {
        HStack {
            Text(ScanCompletionVents.keptLabel)
                .accessibilityIdentifier("scan.ventsKept")
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("scan.ventsKept.value")
        }
        .padding(DetailsToggle.cardRowInsets)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    /// Task b113: the likely rows, then the opener for the others and, once open, their rows, on one
    /// light card with a line between rows, as the Possible Vents list folds them in Review in 3D.
    private func candidatesCard(_ section: ScanCompletionVentSection, _ model: HVACCandidateReviewModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rows(section.likely, model)
            if !section.others.isEmpty {
                if !section.likely.isEmpty { rowDivider }
                DetailsToggle(
                    title: HVACCandidateText.othersTitle(count: section.others.count),
                    isOpen: $showsOthers,
                    identifier: "scan.vents.others",
                    look: .cardRow
                )
                if showsOthers {
                    rowDivider
                    rows(section.others, model)
                }
            }
        }
        .padding(.vertical, 4)
        // As wide as the Vents Kept row above it, however short its rows are.
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    /// The rows of the Possible Vents list, one under the other with a line between them.
    @ViewBuilder
    private func rows(_ rows: [HVACCandidateRow], _ model: HVACCandidateReviewModel) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 { rowDivider }
            HVACCandidateRowView(
                row: row,
                model: model,
                picture: model.pictures[row.id],
                onConfirm: { confirmTarget = HVACCandidateConfirmTarget(row: row, review: model) },
                onShowPicture: { enlargedPicture = $0 },
                onShowInRoom: { roomTarget = HVACCandidateRoomTarget(candidateID: row.id, review: model) }
            )
            .padding(.vertical, 8)
            .padding(.horizontal, Self.cardInset)
        }
    }

    /// The line between two rows of a card, inset as the text.
    private var rowDivider: some View {
        Divider().padding(.horizontal, Self.cardInset)
    }

    /// While the confirm sheet or the room is open their own error text is shown instead.
    private var errorBinding: Binding<Bool> {
        Binding(
            get: { model?.errorMessage != nil && confirmTarget == nil && roomTarget == nil },
            set: { if !$0 { model?.errorMessage = nil } }
        )
    }
}
