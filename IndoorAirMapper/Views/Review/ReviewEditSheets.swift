import SwiftUI
import IndoorAirMapperCore

/// Edit a sampler without live AR (D8): all metadata plus a typed X/Y/Z position.
struct ReviewSamplerEditSheet: View {
    let model: RoomReviewModel
    let sampler: SamplerAnnotation

    @Environment(\.dismiss) private var dismiss
    @State private var values: SamplerFormValues
    @State private var position: ReviewPositionForm
    @State private var isSaving = false
    private let originalValues: SamplerFormValues

    init(model: RoomReviewModel, sampler: SamplerAnnotation) {
        self.model = model
        self.sampler = sampler
        let initial = ReviewSamplerForm.values(from: sampler)
        originalValues = initial
        _values = State(initialValue: initial)
        _position = State(initialValue: ReviewPositionForm(position: sampler.transform.position))
    }

    private var issues: [SamplerFormIssue] {
        let others = model.annotations.samplers.filter { $0.id != sampler.id }.map(\.samplerID)
        return SamplerFormValidator.issues(for: values, existingSamplerIDs: others)
    }

    private var canSave: Bool {
        !issues.contains(where: SamplerFormValidator.isBlocking) && position.issue() == nil && !isSaving
    }

    private var typeOptions: [String] {
        var options = SamplerFormValidator.knownSamplerTypes
        if let current = sampler.samplerType, !options.contains(current) { options.append(current) }
        return options
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Sampler ID", text: $values.samplerID)
                        .accessibilityIdentifier("review.edit.samplerID")
                    Picker("Type", selection: $values.samplerType) {
                        Text("Not recorded").tag(String?.none)
                        ForEach(typeOptions, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    LabeledContent("Intake height") {
                        TextField("Intake height", text: $values.intakeHeightText, prompt: Text("1.24"))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("Cartridge ID", text: $values.cartridgeID)
                    TextField("Notes", text: $values.notes, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityIdentifier("review.edit.notes")
                } header: {
                    Text("Air sampler")
                } footer: {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        Text(Self.message(for: issue))
                            .foregroundStyle(SamplerFormValidator.isBlocking(issue) ? .red : .orange)
                    }
                }
                ReviewPositionSection(position: $position)
            }
            .navigationTitle("Edit Sampler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("review.edit.save")
                }
            }
        }
    }

    private func save() {
        isSaving = true
        Task {
            let saved = await model.saveSampler(id: sampler.id, values: values, originalValues: originalValues, position: position)
            isSaving = false
            if saved { dismiss() }
        }
    }

    private static func message(for issue: SamplerFormIssue) -> String {
        switch issue {
        case .samplerIDRequired: return "Enter a sampler ID."
        case .duplicateSamplerID(let id): return "Another sampler in this room is already called \(id). You can still save."
        case .intakeHeightNotANumber: return "Intake height must be a number of meters, for example 1.24."
        case .intakeHeightOutOfRange: return "Intake height must be between 0 and 10 meters."
        }
    }
}

/// Edit a vent without live AR: type, size, discharge pattern for supplies (spec §41), notes, and position.
struct ReviewHVACEditSheet: View {
    let model: RoomReviewModel
    let hvac: HVACAnnotation

    @Environment(\.dismiss) private var dismiss
    @State private var form: ReviewHVACForm
    @State private var position: ReviewPositionForm
    @State private var isSaving = false

    init(model: RoomReviewModel, hvac: HVACAnnotation) {
        self.model = model
        self.hvac = hvac
        _form = State(initialValue: ReviewHVACForm(hvac: hvac))
        _position = State(initialValue: ReviewPositionForm(position: hvac.transform.position))
    }

    private var canSave: Bool {
        form.issues().isEmpty && position.issue() == nil && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $form.type) {
                        ForEach(HVACType.allCases, id: \.self) { Text(ReviewInspectorFormatter.title(for: $0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    VentTypeHelpButton()
                    if form.asksDischargePattern {
                        Picker("Approximate discharge pattern", selection: $form.dischargePattern) {
                            ForEach(DischargePattern.allCases, id: \.self) { Text(ReviewInspectorFormatter.title(for: $0)).tag($0) }
                        }
                    }
                    meterField("Width", text: $form.widthText)
                    meterField("Height", text: $form.heightText)
                    TextField("Notes", text: $form.notes, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("HVAC feature")
                } footer: {
                    VStack(alignment: .leading) {
                        Text("Leave a size empty if it was not measured.")
                        ForEach(form.issues(), id: \.self) { issue in
                            Text(ReviewHVACForm.message(for: issue)).foregroundStyle(.red)
                        }
                    }
                }
                ReviewPositionSection(position: $position)
            }
            .navigationTitle("Edit HVAC Feature")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("review.edit.save")
                }
            }
        }
    }

    private func meterField(_ label: String, text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text("Not measured"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }

    private func save() {
        isSaving = true
        Task {
            let saved = await model.saveHVAC(id: hvac.id, form: form, position: position)
            isSaving = false
            if saved { dismiss() }
        }
    }
}

/// Typed X/Y/Z in the room's stored coordinates. A typed position is saved as "typed by hand", never
/// as a LiDAR placement (spec §4, D8).
private struct ReviewPositionSection: View {
    @Binding var position: ReviewPositionForm

    var body: some View {
        Section {
            axisField("X", text: $position.xText, identifier: "review.edit.x")
            axisField("Y (height)", text: $position.yText, identifier: "review.edit.y")
            axisField("Z", text: $position.zText, identifier: "review.edit.z")
        } header: {
            Text("Position in meters")
        } footer: {
            if let issue = position.issue() {
                Text(issue).foregroundStyle(.red)
            } else if position.isEdited {
                Text("This position will be saved as typed by hand, not as a LiDAR placement.")
            } else {
                Text("Room coordinates from the scan. Change a value only if you know the correct position.")
            }
        }
    }

    private func axisField(_ label: String, text: Binding<String>, identifier: String) -> some View {
        LabeledContent(label) {
            TextField(label, text: text)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(identifier)
        }
    }
}
