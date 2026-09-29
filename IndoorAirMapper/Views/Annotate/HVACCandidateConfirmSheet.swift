import IndoorAirMapperCore
import SwiftUI

/// "What is this?" after Confirm (spec §35), with the way the air blows for supplies (spec §41).
struct HVACCandidateConfirmSheet: View {
    let row: HVACCandidateRow
    let isSaving: Bool
    /// Shown inside the sheet, because an alert of the presenting view would sit behind it.
    let errorMessage: String?
    /// The vent type suggestion for this candidate (Task 19), loaded by the review model outside
    /// this sheet. Plain values: the sheet never reads the presenting view's optional state.
    let suggestionState: HVACCandidateReviewModel.SuggestionState
    /// The picture the app took of it, as the list shows it (task 37), nil when there is none.
    let picture: HVACCandidatePicture?
    /// The third value is the suggestion that was on screen when Save was tapped.
    let onSave: (HVACType, VentDirectionStoredValues, VentTypeSuggestion?) -> Void
    /// Offered inside the sheet when the suggester says this may not be a vent.
    let onReject: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var type = HVACCandidateText.defaultType
    /// Framed by the pose the confirm saves, so the dial shows the same sides afterwards.
    @State private var direction: VentDirectionForm
    /// Once the person picks a type, a suggestion that arrives later never changes it.
    @State private var userChoseType = false

    init(
        row: HVACCandidateRow,
        isSaving: Bool,
        errorMessage: String?,
        suggestionState: HVACCandidateReviewModel.SuggestionState,
        picture: HVACCandidatePicture? = nil,
        onSave: @escaping (HVACType, VentDirectionStoredValues, VentTypeSuggestion?) -> Void,
        onReject: @escaping () -> Void
    ) {
        self.row = row
        self.isSaving = isSaving
        self.errorMessage = errorMessage
        self.suggestionState = suggestionState
        self.picture = picture
        self.onSave = onSave
        self.onReject = onReject
        _direction = State(initialValue: VentDirectionForm(candidate: row.candidate))
    }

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
                    if let picture, let image = UIImage(data: picture.jpegData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Picture the app took of it")
                            .accessibilityIdentifier("hvacConfirm.picture")
                    }
                    LabeledContent("Location", value: row.contextText)
                    Text(row.sizeText)
                    Text(row.confidenceText)
                    // Task 41: what the picture looks like, information (task 39): a plain line.
                    ForEach(row.lookTexts, id: \.self) { line in
                        Text(line).foregroundStyle(.secondary).accessibilityIdentifier("hvacConfirm.look")
                    }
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
                    Section {
                        VentDirectionControl(form: $direction, landmarks: [], identifierPrefix: "hvacConfirm")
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
                    Button("Save") { onSave(type, direction.storedValues.forType(type), suggestionState.suggestion) }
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
