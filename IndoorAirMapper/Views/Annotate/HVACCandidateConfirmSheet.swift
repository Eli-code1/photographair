import IndoorAirMapperCore
import SwiftUI

/// "What is this?" after Confirm (spec §35), with the discharge pattern for supplies (spec §41).
struct HVACCandidateConfirmSheet: View {
    let row: HVACCandidateRow
    let isSaving: Bool
    /// Shown inside the sheet, because an alert of the presenting view would sit behind it.
    let errorMessage: String?
    /// The vent type suggestion for this candidate (Task 19), loaded by the review model outside
    /// this sheet. Plain values: the sheet never reads the presenting view's optional state.
    let suggestionState: HVACCandidateReviewModel.SuggestionState
    /// The third value is the suggestion that was on screen when Save was tapped.
    let onSave: (HVACType, DischargePattern, VentTypeSuggestion?) -> Void
    /// Offered inside the sheet when the suggester says this may not be a vent.
    let onReject: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var type = HVACCandidateText.defaultType
    @State private var dischargePattern = HVACCandidateText.defaultDischargePattern
    /// Once the person picks a type, a suggestion that arrives later never changes it.
    @State private var userChoseType = false

    private var typeSelection: Binding<HVACType> {
        Binding(get: { type }, set: { type = $0; userChoseType = true })
    }

    private var mayNotBeVent: Bool {
        suggestionState.suggestion?.likelihood == .unlikelyVent
    }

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
                    // Includes the "How to tell" button.
                    VentTypeSuggestionRow(suggestion: suggestionState.suggestion, features: suggestionState.features, isLoading: suggestionState.isLoading)
                    Picker(HVACCandidateText.confirmQuestion, selection: typeSelection) {
                        ForEach(HVACCandidateText.typeChoices, id: \.value) { choice in
                            Text(choice.title).tag(choice.value)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("hvacConfirm.typePicker")
                }
                if mayNotBeVent {
                    Section {
                        Button(VentSuggestionText.rejectCandidate, role: .destructive) { onReject() }
                            .disabled(isSaving)
                            .accessibilityIdentifier("hvacConfirm.rejectButton")
                    }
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
            .onAppear { preselect(suggestionState.suggestion) }
            .onChange(of: suggestionState.suggestion) { _, newValue in preselect(newValue) }
            .navigationTitle(HVACCandidateText.confirmSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("hvacConfirm.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(type, HVACCandidateText.dischargePattern(for: type, chosen: dischargePattern), suggestionState.suggestion) }
                        .disabled(isSaving)
                        .accessibilityIdentifier("hvacConfirm.saveButton")
                }
            }
        }
    }

    /// The suggestion only pre-selects; it never overrides a choice the person already made.
    private func preselect(_ suggestion: VentTypeSuggestion?) {
        guard let suggestion, !userChoseType else { return }
        type = suggestion.suggestedType
    }
}
