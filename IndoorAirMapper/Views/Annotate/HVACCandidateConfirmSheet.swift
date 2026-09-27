import IndoorAirMapperCore
import SwiftUI

/// "What is this?" after Confirm (spec §35), with the discharge pattern for supplies (spec §41).
struct HVACCandidateConfirmSheet: View {
    let row: HVACCandidateRow
    let isSaving: Bool
    let onSave: (HVACType, DischargePattern) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var type = HVACCandidateText.defaultType
    @State private var dischargePattern = HVACCandidateText.defaultDischargePattern

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Location", value: row.contextText)
                    Text(row.sizeText)
                    Text(row.confidenceText)
                }
                Section(HVACCandidateText.confirmQuestion) {
                    Picker(HVACCandidateText.confirmQuestion, selection: $type) {
                        ForEach(HVACCandidateText.typeChoices, id: \.value) { choice in
                            Text(choice.title).tag(choice.value)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("hvacConfirm.typePicker")
                }
                if type == .supply {
                    Section(HVACCandidateText.dischargeQuestion) {
                        Picker(HVACCandidateText.dischargeQuestion, selection: $dischargePattern) {
                            ForEach(HVACCandidateText.dischargeChoices, id: \.value) { choice in
                                Text(choice.title).tag(choice.value)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("hvacConfirm.dischargePicker")
                    }
                }
            }
            .navigationTitle("Confirm HVAC Feature")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("hvacConfirm.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(type, type == .supply ? dischargePattern : .unknown) }
                        .disabled(isSaving)
                        .accessibilityIdentifier("hvacConfirm.saveButton")
                }
            }
        }
    }
}
