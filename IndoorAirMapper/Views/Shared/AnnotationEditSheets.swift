import SwiftUI
import IndoorAirMapperCore

/// Edit a sampler: all metadata plus a typed X/Y/Z position (D8). Shared by the 3D review and the
/// live AR screen, so each screen passes what the sheet needs and saves through its own model.
struct SamplerEditSheet: View {
    typealias Save = (_ values: SamplerFormValues, _ originalValues: SamplerFormValues, _ position: ReviewPositionForm) async -> Bool

    let sampler: SamplerAnnotation
    let otherSamplerIDs: [String]
    let onSave: Save

    @Environment(\.dismiss) private var dismiss
    @State private var values: SamplerFormValues
    @State private var position: ReviewPositionForm
    @State private var isSaving = false
    private let originalValues: SamplerFormValues

    init(sampler: SamplerAnnotation, otherSamplerIDs: [String], onSave: @escaping Save) {
        self.sampler = sampler
        self.otherSamplerIDs = otherSamplerIDs
        self.onSave = onSave
        let initial = ReviewSamplerForm.values(from: sampler)
        originalValues = initial
        _values = State(initialValue: initial)
        _position = State(initialValue: ReviewPositionForm(position: sampler.transform.position))
    }

    private var issues: [SamplerFormIssue] {
        SamplerFormValidator.issues(for: values, existingSamplerIDs: otherSamplerIDs)
    }

    private var canSave: Bool {
        !issues.contains(where: SamplerFormValidator.isBlocking) && position.issue() == nil && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                SamplerFieldsSection(values: $values, issues: issues, identifierPrefix: "review.edit")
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
            let saved = await onSave(values, originalValues, position)
            isSaving = false
            if saved { dismiss() }
        }
    }
}

/// The spec §21 sampler fields (Sampler ID, Type, Intake Height, Cartridge ID, Notes) with the
/// validator's messages. Used by the edit sheet and by the form shown right after AR placement.
/// The spec §21 sampler fields (Sampler ID, Type, Cartridge ID, Notes) with the validator's
/// messages. Used by the edit sheet and by the form shown right after AR placement. There is no
/// intake height field: it is derived from the 3D reconstruction (height above the floor).
struct SamplerFieldsSection: View {
    @Binding var values: SamplerFormValues
    let issues: [SamplerFormIssue]
    let identifierPrefix: String

    private var choice: Binding<SamplerTypeChoice> {
        Binding(
            get: { SamplerTypeChoice(samplerType: values.samplerType) },
            set: { values.samplerType = $0 == .other ? nil : $0.rawValue }
        )
    }

    private var otherType: Binding<String> {
        Binding(
            get: { SamplerTypeChoice(samplerType: values.samplerType).otherText(from: values.samplerType) },
            set: { values.samplerType = SamplerTypeChoice.other.storedType(otherText: $0) }
        )
    }

    var body: some View {
        Section {
            TextField("Sampler ID", text: $values.samplerID)
                .accessibilityIdentifier("\(identifierPrefix).samplerID")
            Picker("Type", selection: choice) {
                ForEach(SamplerTypeChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .accessibilityIdentifier("\(identifierPrefix).type")
            if choice.wrappedValue == .other {
                TextField("Sampler type", text: otherType, prompt: Text("Type of sampler"))
                    .accessibilityIdentifier("\(identifierPrefix).otherType")
            }
            TextField("Cartridge ID", text: $values.cartridgeID)
            TextField("Notes", text: $values.notes, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("\(identifierPrefix).notes")
        } header: {
            Text("Air sampler")
        } footer: {
            ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                Text(Self.message(for: issue))
                    .foregroundStyle(SamplerFormValidator.isBlocking(issue) ? .red : .orange)
            }
        }
    }

    static func message(for issue: SamplerFormIssue) -> String {
        switch issue {
        case .samplerIDRequired: return "Enter a sampler ID."
        case .duplicateSamplerID(let id): return "Another sampler in this room is already called \(id). You can still save."
        }
    }
}

/// Edit a vent: type, size, discharge pattern for supplies (spec §41), notes, and position.
/// Shared by the 3D review and the live AR screen.
struct HVACEditSheet: View {
    typealias Save = (_ form: ReviewHVACForm, _ position: ReviewPositionForm) async -> Bool

    let hvac: HVACAnnotation
    let onSave: Save

    @Environment(\.dismiss) private var dismiss
    @State private var form: ReviewHVACForm
    @State private var position: ReviewPositionForm
    @State private var isSaving = false

    init(hvac: HVACAnnotation, onSave: @escaping Save) {
        self.hvac = hvac
        self.onSave = onSave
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
            let saved = await onSave(form, position)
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
