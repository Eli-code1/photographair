import IndoorAirMapperCore
import SwiftUI

/// The type after Confirm (spec §35), as task 66's one picture question, with the way the air
/// blows for supplies (spec §41).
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
    /// The type to store, the answer it came from, the way the air blows, and the suggestion that
    /// was known when Save was tapped (kept with the vent; it outlines the likely answer).
    let onSave: (HVACType, VentAirAnswer?, VentDirectionStoredValues, VentTypeSuggestion?) -> Void
    /// Offered inside the sheet when the suggester says this may not be a vent.
    let onReject: () -> Void
    @Environment(\.dismiss) private var dismiss
    /// Task 66: the answer to "Does air come out of it, or go in?". Design A: the suggested tile is
    /// chosen until the person chooses one.
    @State private var choice = VentAirChoice()
    /// Framed by the pose the confirm saves, so the dial shows the same sides afterwards.
    @State private var direction: VentDirectionForm

    init(
        row: HVACCandidateRow,
        isSaving: Bool,
        errorMessage: String?,
        suggestionState: HVACCandidateReviewModel.SuggestionState,
        picture: HVACCandidatePicture? = nil,
        onSave: @escaping (HVACType, VentAirAnswer?, VentDirectionStoredValues, VentTypeSuggestion?) -> Void,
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

    private var type: HVACType { choice.storedType(shape: row.candidate.shape) }

    /// Preselected: from where the vent is and the shape it was seen as, and the suggestion.
    private var likely: VentAirAnswer? {
        VentAirAnswerRule.likely(surface: row.score.surfaceContext, shape: row.candidate.shape, suggestedType: suggestionState.suggestion?.suggestedType)
    }

    private var mayNotBeVent: Bool {
        suggestionState.suggestion?.likelihood == .unlikelyVent
    }

    var body: some View {
        NavigationStack {
            Form {
                // Build 79: the error, the picture, the place and size, and the may-not-be line in one
                // block on the background, so they don't each take a row's height with gaps between.
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.red)
                                .accessibilityIdentifier("hvacConfirm.error")
                        }
                        if let picture, let image = UIImage(data: picture.jpegData) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                // Task b80 (item 11): on the same left edge as the lines under it.
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel("Picture the app took of it")
                                .accessibilityIdentifier("hvacConfirm.picture")
                        }
                        // Task 56: the picture and the size; the type choices below.
                        Text(row.placeAndSizeText)
                            .accessibilityIdentifier("hvacConfirm.placeAndSize")
                        if mayNotBeVent {
                            // What the user should know before he decides: a calm line (task 39).
                            Text(VentSuggestionText.mayNotBeVent)
                                .accessibilityIdentifier("ventSuggestion.mayNotBeVent")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .plainLine()
                }
                Section {
                    VentAirQuestion(choice: $choice, likely: likely, identifierPrefix: "hvacConfirm", isWorking: suggestionState.isLoading)
                    VentTypeHelpButton()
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
            .navigationTitle(HVACCandidateText.confirmSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("hvacConfirm.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(type, choice.answer, direction.storedValues.forType(type), suggestionState.suggestion) }
                        .disabled(isSaving)
                        .accessibilityIdentifier("hvacConfirm.saveButton")
                }
            }
        }
        // Cancel is the only way out without saving: a tap beside the form must not throw away what was typed.
        .interactiveDismissDisabled()
    }

}
