import SwiftUI
import IndoorAirMapperCore

/// Task 30: "Changes" on the room screen. Every recorded change of a door, window, or room-wide
/// answer, newest first, in plain words. A row opens its note and correction actions.
struct RoomChangesSection: View {
    let projectID: UUID
    let roomID: UUID
    /// Bumped by the room screen after it logged a changed answer, so the list reloads.
    let revision: Int
    /// The room form's current answers. When one changes while some doors or windows have their own
    /// answer, the user is asked whether they change too, so nothing is replaced without asking.
    let doorState: OpeningState?
    let windowState: OpeningState?
    let onRoomWideValue: (OpeningLogTarget, String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var model: RoomChangesModel?
    @State private var isAdding = false
    @State private var openEntryID: UUID?
    @State private var pendingQuestion: PendingRoomAnswer?

    var body: some View {
        Section {
            if let model {
                let rows = model.rows(now: Date())
                if rows.isEmpty {
                    Text("No changes recorded yet.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("room.changes.empty")
                }
                ForEach(rows) { row in
                    Button {
                        openEntryID = row.id
                    } label: {
                        RoomChangeRowLabel(row: row)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("room.changes.row")
                }
                if model.canAdd {
                    Button("Add a Change", systemImage: "plus") { isAdding = true }
                        .accessibilityIdentifier("room.changes.add")
                }
            }
        } header: {
            Text("Changes")
        } footer: {
            Text("Every change of a door, a window, or the heating answer is kept. Entries cannot be deleted. Correct a wrong entry by opening it.")
        }
        .task(id: revision) {
            let current = model ?? RoomChangesModel(store: environment.projectStore, projectID: projectID, roomID: roomID)
            current.onRoomWideValue = onRoomWideValue
            model = current
            await current.load()
        }
        .onChange(of: doorState) { old, new in ask(old: old, new: new, kind: .door) }
        .onChange(of: windowState) { old, new in ask(old: old, new: new, kind: .window) }
        .confirmationDialog(
            pendingQuestion?.question.title ?? "",
            isPresented: Binding(get: { pendingQuestion != nil }, set: { if !$0 { pendingQuestion = nil } }),
            titleVisibility: .visible,
            presenting: pendingQuestion
        ) { pending in
            Button(pending.question.allButton) {
                Task { await model?.applyRoomAnswer(pending.answer, to: pending.items) }
            }
            .accessibilityIdentifier("room.changes.roomAnswer.all")
            Button(pending.question.othersButton, role: .cancel) {}
                .accessibilityIdentifier("room.changes.roomAnswer.others")
        } message: { pending in
            Text(pending.question.message)
        }
        .sheet(isPresented: $isAdding) {
            if let model {
                AddOpeningChangeSheet(model: model)
            }
        }
        .sheet(item: Binding(get: { openEntryID.map(EntryID.init) }, set: { openEntryID = $0?.id })) { item in
            if let model, let entry = model.entry(item.id) {
                OpeningChangeEntrySheet(model: model, entry: entry)
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { model?.errorMessage != nil }, set: { if !$0 { model?.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model?.errorMessage ?? "")
        }
    }

    /// A first value is the room being loaded, not a change by the user.
    private func ask(old: OpeningState?, new: OpeningState?, kind: SurfaceKind) {
        guard let old, let new, old != new, let model else { return }
        Task {
            let items = await model.ownAnswersDiffering(from: new, kind: kind)
            guard !items.isEmpty else { return }
            pendingQuestion = PendingRoomAnswer(answer: new, items: items, question: OpeningStateText.roomAnswerQuestion(kind: kind, names: items.map(\.name)))
        }
    }

    private struct PendingRoomAnswer {
        var answer: OpeningState
        var items: [RoomOpeningItem]
        var question: OpeningStateText.RoomAnswerQuestion
    }

    private struct EntryID: Identifiable {
        var id: UUID
    }
}

private struct RoomChangeRowLabel: View {
    let row: OpeningChangeRow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.text)
                .strikethrough(row.isCorrected)
                .foregroundStyle(row.isCorrected ? .secondary : .primary)
            if let detail = row.detail {
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(row.notes.enumerated()), id: \.offset) { _, note in
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
