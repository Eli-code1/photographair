import SwiftUI
import IndoorAirMapperCore

/// Task 30: "Changes" on the room screen. Every recorded change of a door, window, or room-wide
/// answer, newest first, in plain words. A row opens its note and correction actions.
struct RoomChangesSection: View {
    let projectID: UUID
    let roomID: UUID
    /// Bumped by the room screen after it logged a changed answer, so the list reloads.
    let revision: Int
    let onRoomWideValue: (OpeningLogTarget, String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var model: RoomChangesModel?
    @State private var isAdding = false
    @State private var openEntryID: UUID?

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
