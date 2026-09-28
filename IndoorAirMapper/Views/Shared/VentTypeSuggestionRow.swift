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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let suggestion {
                if suggestion.likelihood == .unlikelyVent {
                    Label(VentSuggestionText.mayNotBeVent, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("ventSuggestion.mayNotBeVent")
                }
                Label(VentSuggestionText.suggestedType(suggestion.suggestedType), systemImage: "sparkles")
                    .font(.headline)
                    .accessibilityIdentifier("ventSuggestion.type")
                if let because = features.flatMap(VentSuggestionText.suggestedBecause) {
                    Text(because)
                        .font(.subheadline)
                        .accessibilityIdentifier("ventSuggestion.because")
                }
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
