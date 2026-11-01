import SwiftUI
import IndoorAirMapperCore

/// What "Why here?" opens. It holds a copy of the one suggestion it was opened for, so it never
/// reads the model and cannot show a spot that was worked out again meanwhile.
struct ReviewWhyHereItem: Identifiable {
    let suggestion: PlacementGuidanceSuggestion
    let note: String
    var id: UUID { suggestion.id }
}

/// Every principle for one suggested spot: its title, the measured value in words, and its mark
/// as a word with a symbol. Relaxed rules and weaknesses come first, the fixed note last.
struct ReviewWhyHereSheet: View {
    let item: ReviewWhyHereItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                let lead = item.suggestion.whyHereLead
                if !lead.isEmpty {
                    Section("Keep in mind") {
                        ForEach(Array(lead.enumerated()), id: \.offset) { index, sentence in
                            Label(sentence, systemImage: ReviewSuggestionSymbols.keepInMind)
                                .accessibilityIdentifier("review.why.lead.\(index)")
                                .plainLine()
                        }
                    }
                }
                Section {
                    // Everything on this sheet only says something: on the screen's background.
                    Group {
                        Text(item.suggestion.sentence)
                            .accessibilityIdentifier("review.why.sentence")
                        // Design batch C: these were in the panel row's Details fold, which went.
                        if let standLine = item.suggestion.standLine {
                            Text(standLine)
                                .font(.callout.weight(.medium))
                        }
                        if let note = item.suggestion.note {
                            Text(note)
                                .font(.callout.weight(.medium))
                        }
                    }
                    .plainLine()
                } header: {
                    Text(item.suggestion.label)
                }
                Section("The principles") {
                    ForEach(item.suggestion.whyHere, id: \.principle) { check in
                        ReviewPrincipleCheckRow(check: check)
                            .plainLine()
                    }
                }
                if let facing = item.suggestion.facing {
                    Section("Which way it faces") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(facing.sentence).font(.headline)
                            ForEach(Array(facing.measured.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("review.why.facing")
                        .plainLine()
                    }
                }
                Section {
                    Text(item.note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("review.why.note")
                        .plainLine()
                }
            }
            .accessibilityIdentifier("review.why")
            .navigationTitle("Why Here?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("review.why.done")
                }
            }
        }
    }
}

private struct ReviewPrincipleCheckRow: View {
    let check: PlacementPrincipleCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(check.principle.title).font(.headline)
                Spacer()
                Label(check.mark.word, systemImage: check.mark.symbolName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tint)
            }
            Text(check.sentence)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.why.principle.\(check.principle.rawValue)")
    }

    /// Only a help to the word and the symbol, which carry the meaning on their own.
    private var tint: Color {
        switch check.mark {
        case .fits: return .green
        case .weak: return .orange
        case .notSuggested: return .red
        case .notKnown: return .secondary
        }
    }
}
