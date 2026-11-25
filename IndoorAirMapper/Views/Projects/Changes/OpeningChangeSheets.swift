import SwiftUI
import IndoorAirMapperCore

/// Task 30: record a change, also one that happened earlier ("the door was opened at about 8:30").
struct AddOpeningChangeSheet: View {
    let model: RoomChangesModel

    @Environment(\.dismiss) private var dismiss
    @State private var targetID: String = ""
    @State private var value: String = ""
    @State private var occurredAt = Date()
    @State private var note = ""
    @State private var isSaving = false

    private var option: OpeningChangeTargetOption? {
        model.targets.first { $0.id == targetID } ?? model.targets.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(RoomChangesText.whatChangedLabel, selection: $targetID) {
                        ForEach(model.targets) { Text($0.name).tag($0.id) }
                    }
                    .accessibilityIdentifier("changes.add.target")
                    if let option {
                        Picker(RoomChangesText.newStateLabel, selection: $value) {
                            ForEach(option.choices, id: \.self) { Text(OpeningChangeForm.title(forValue: $0, target: option.target)).tag($0) }
                        }
                        .accessibilityIdentifier("changes.add.value")
                    }
                    DatePicker(RoomChangesText.whenLabel, selection: $occurredAt, in: ...Date())
                        .accessibilityIdentifier("changes.add.time")
                }
                Section(RoomChangesText.noteHeader) {
                    TextField(RoomChangesText.optionalPlaceholder, text: $note, axis: .vertical)
                        .lineLimit(1...4)
                }
            }
            .navigationTitle(RoomChangesText.addChangeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(RoomChangesText.cancelButton) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(RoomChangesText.saveButton) {
                        guard let option else { return }
                        isSaving = true
                        Task {
                            if await model.addChange(option: option, value: value, occurredAt: occurredAt, note: note) { dismiss() }
                            isSaving = false
                        }
                    }
                    .disabled(option == nil || value.isEmpty || isSaving)
                    .accessibilityIdentifier("changes.add.save")
                }
            }
            .onAppear { choose(model.targets.first) }
            .onChange(of: targetID) { _, _ in choose(option) }
        }
        // Cancel is the only way out without saving: a tap beside the form must not throw away what was typed.
        .interactiveDismissDisabled()
    }

    /// A new target starts on its first choice, so the value always fits the target.
    private func choose(_ option: OpeningChangeTargetOption?) {
        guard let option else { return }
        if targetID.isEmpty { targetID = option.id }
        if !option.choices.contains(value) { value = option.choices.first ?? "" }
    }
}

/// Task 30: one entry of the list, with its notes. A note or a correction is added as a new
/// entry; the entry itself never changes.
struct OpeningChangeEntrySheet: View {
    let model: RoomChangesModel
    let entry: OpeningStateLogEntry

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var correctedValue = ""
    @State private var correctionNote = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // What the log says, on the screen's background; the two forms below are the rows.
                    Group {
                        Text(OpeningStateText.sentence(for: entry))
                            .font(.headline)
                        Text(OpeningStateText.time(entry.occurredAt, now: Date()))
                            .foregroundStyle(.secondary)
                        ForEach(Array(([entry.note] + model.log.notes(for: entry.id).map(\.note)).compactMap { $0 }.enumerated()), id: \.offset) { _, text in
                            Text(text)
                        }
                    }
                    .plainLine()
                }
                Section {
                    TextField(RoomChangesText.notePlaceholder, text: $note, axis: .vertical)
                        .lineLimit(1...4)
                        .accessibilityIdentifier("changes.entry.note")
                    Button(RoomChangesText.addNoteButton) { save { await model.addNote(to: entry, text: note) } }
                        .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                } header: {
                    Text(RoomChangesText.addNoteSection)
                }
                if entry.kind != .note {
                    Section {
                        Picker(RoomChangesText.reallyWasLabel, selection: $correctedValue) {
                            ForEach(OpeningChangeForm.choices(for: entry), id: \.self) { Text(OpeningChangeForm.title(forValue: $0, target: entry.target)).tag($0) }
                        }
                        TextField(RoomChangesText.whyPlaceholder, text: $correctionNote)
                        Button(RoomChangesText.saveCorrectionButton) { save { await model.correct(entry, to: correctedValue, note: correctionNote) } }
                            .disabled(correctedValue.isEmpty || correctedValue == entry.newValue || isSaving)
                            .accessibilityIdentifier("changes.entry.correct")
                    } header: {
                        Text(RoomChangesText.correctSection)
                    } footer: {
                        Text(RoomChangesText.correctFooter)
                    }
                }
            }
            .navigationTitle(RoomChangesText.entryTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(RoomChangesText.closeButton) { dismiss() } }
            }
            .onAppear { correctedValue = entry.newValue ?? "" }
        }
    }

    private func save(_ action: @escaping () async -> Bool) {
        isSaving = true
        Task {
            if await action() { dismiss() }
            isSaving = false
        }
    }
}
