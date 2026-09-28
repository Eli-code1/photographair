import IndoorAirMapperCore
import SwiftUI

/// "What is this?" after Confirm (spec §35), with the discharge pattern for supplies (spec §41).
struct HVACCandidateConfirmSheet: View {
    let row: HVACCandidateRow
    let isSaving: Bool
    /// Shown inside the sheet, because an alert of the presenting view would sit behind it.
    let errorMessage: String?
    let onSave: (HVACType, DischargePattern) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var type = HVACCandidateText.defaultType
    @State private var dischargePattern = HVACCandidateText.defaultDischargePattern

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("hvacConfirm.error")
                    }
                }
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
                    // How to tell the types apart by looking and with a strip of tissue (Task 19).
                    VentTypeHelpButton()
                }
                if HVACCandidateText.asksDischargePattern(for: type) {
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
            .navigationTitle(HVACCandidateText.confirmSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("hvacConfirm.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(type, HVACCandidateText.dischargePattern(for: type, chosen: dischargePattern)) }
                        .disabled(isSaving)
                        .accessibilityIdentifier("hvacConfirm.saveButton")
                }
            }
        }
    }
}
