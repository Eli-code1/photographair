import IndoorAirMapperCore
import SwiftUI

/// The vent type suggestion inside the candidate confirm sheet. Reads only its own two values, so
/// it is safe in sheet content whose item may be cleared while the sheet is still on screen.
struct VentTypeSuggestionRow: View {
    let suggestion: VentTypeSuggestion?
    let isLoading: Bool

    var body: some View {
        if let suggestion {
            VStack(alignment: .leading, spacing: 6) {
                if suggestion.likelihood == .unlikelyVent {
                    Label(VentSuggestionText.mayNotBeVent, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("ventSuggestion.mayNotBeVent")
                }
                Label(VentSuggestionText.suggestedType(suggestion.suggestedType), systemImage: "sparkles")
                    .font(.headline)
                    .accessibilityIdentifier("ventSuggestion.type")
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
            .padding(.vertical, 2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ventSuggestion.row")
        } else if isLoading {
            HStack(spacing: 8) {
                ProgressView()
                Text(VentSuggestionText.loading).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("ventSuggestion.loading")
        }
    }
}
