import IndoorAirMapperCore
import SwiftUI

/// The vent type suggestion inside a confirm sheet. Reads only the values passed in, so it is safe
/// in sheet content whose item may be cleared while the sheet is still on screen. `features` are
/// the measured features the suggestion was made from; the "Suggested because" line is built from
/// them, never from model text.
struct VentTypeSuggestionRow: View {
    let suggestion: VentTypeSuggestion?
    let features: VentFeatureSummary?
    let isLoading: Bool
    /// Task 56, the confirm sheet: the suggested type and one short line why. The vent suggestion
    /// test of Settings keeps the full row.
    var isShort = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let suggestion {
                if suggestion.likelihood == .unlikelyVent {
                    // What the user should know before he decides: a calm line (task 39).
                    Text(VentSuggestionText.mayNotBeVent)
                        .accessibilityIdentifier("ventSuggestion.mayNotBeVent")
                }
                // Task 61: "Suggested type: Unknown HVAC" read like a type. The line says plainly
                // that the app cannot tell, and the choices below stay the way to answer.
                Label(VentSuggestionText.headline(for: suggestion), systemImage: suggestion.suggestedType == .unknown ? "questionmark.circle" : "sparkles")
                    .font(.headline)
                    .accessibilityIdentifier("ventSuggestion.type")
                if let because = features.flatMap(isShort ? VentSuggestionText.shortSuggestedBecause : VentSuggestionText.suggestedBecause) {
                    Text(because)
                        .font(.subheadline)
                        .foregroundStyle(isShort ? .secondary : .primary)
                        .accessibilityIdentifier("ventSuggestion.because")
                }
                if !isShort {
                    Text(VentSuggestionText.confidence(suggestion.confidence))
                        .font(.subheadline)
                    Text(suggestion.reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ventSuggestion.reason")
                    Text(VentSuggestionText.sourceLabel(suggestion.source))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("ventSuggestion.source")
                }
            } else if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(VentSuggestionText.loading).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("ventSuggestion.loading")
            } else {
                Text(VentSuggestionText.noSuggestion)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ventSuggestion.none")
            }
            VentTypeHelpButton()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ventSuggestion.row")
    }
}
