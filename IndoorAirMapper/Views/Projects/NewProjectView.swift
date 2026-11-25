import SwiftUI
import IndoorAirMapperCore

/// Project form (spec §10). The project is saved as soon as Create is tapped (spec §94).
struct NewProjectView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var site = ""
    @State private var date = Date()
    @State private var notes = ""
    @State private var showsCalendar = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(NewProjectText.namePlaceholder, text: $name)
                        .accessibilityIdentifier("newProject.nameField")
                } header: {
                    Text(NewProjectText.nameHeader)
                } footer: {
                    Text(NewProjectText.nameFooter)
                }
                // The owner, 2026-11-18: no Investigator box while the app has no accounts; the iPad's ID already says
                // which iPad recorded a project. Older projects keep theirs, and it still shows and goes with them.
                Section(NewProjectText.detailsHeader) {
                    TextField(NewProjectText.sitePlaceholder, text: $site)
                }
                // The owner, 2026-11-02: the date in Apple's grey pill at the far right looked out of place
                // beside the typed fields. It sits on the left in their font, under its own heading, in the tint because a
                // tap opens the calendar.
                Section(NewProjectText.dateHeader) {
                    Button {
                        withAnimation { showsCalendar.toggle() }
                    } label: {
                        Text(date.formatted(date: .long, time: .omitted))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint(NewProjectText.dateHint)
                    .accessibilityIdentifier("newProject.dateRow")
                    if showsCalendar {
                        DatePicker(NewProjectText.dateHeader, selection: $date, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .labelsHidden()
                            .accessibilityIdentifier("newProject.calendar")
                    }
                }
                Section(NewProjectText.notesHeader) {
                    TextField(NewProjectText.notesHeader, text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle(NewProjectText.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NewProjectText.cancelButton) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(NewProjectText.createButton) { Task { await create() } }
                        .disabled(!canCreate)
                        .accessibilityIdentifier("newProject.createButton")
                }
            }
            .alert(AlertTitles.projectNotCreated, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button(NewProjectText.okButton, role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        // Cancel is the only way out without saving: a tap beside the form must not throw away what was typed.
        .interactiveDismissDisabled()
    }

    private func create() async {
        isSaving = true
        defer { isSaving = false }
        let draft = ProjectDraft(name: name, site: optional(site), date: date, notes: optional(notes))
        do {
            _ = try await environment.projectStore.createProject(draft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func optional(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
