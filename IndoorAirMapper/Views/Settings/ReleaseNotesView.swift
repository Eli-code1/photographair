import IndoorAirMapperCore
import SwiftUI

/// Task 78: what changed in each build, newest first, one tap from Settings. Read from
/// Resources/ReleaseNotes.json. A build's pictures sit above its lines, smaller than on the What's new card.
struct ReleaseNotesView: View {
    private let notes = ReleaseNotesFile.load()

    var body: some View {
        List {
            ForEach(notes?.entries ?? [], id: \.build) { entry in
                Section {
                    ForEach(Array(entry.highlights.enumerated()), id: \.offset) { _, highlight in
                        VStack(alignment: .leading, spacing: 6) {
                            Image(highlight.image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 220, alignment: .leading)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.35), lineWidth: 0.5))
                                .accessibilityHidden(true)
                            // Task b80 (item 25): titles at least as large as the lines they head.
                            Text(highlight.title).font(.headline)
                            Text(highlight.text).detailLine()
                        }
                        .padding(.vertical, 4)
                        .plainLine()
                    }
                    ForEach(Array(entry.lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\u{2022}").foregroundStyle(.secondary)
                            Text(line)
                        }
                        .plainLine()
                    }
                } header: {
                    Text(SettingsText.releaseNotesEntryTitle(build: entry.build, title: entry.title))
                        .font(.headline)
                        // Color.primary: a header dims the style `.primary` to grey.
                        .foregroundStyle(Color.primary)
                        .textCase(nil)
                } footer: {
                    Text(entry.longDate)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("releaseNotes.entry.\(entry.build)")
            }
        }
        .accessibilityIdentifier("releaseNotes.list")
        .navigationTitle(SettingsText.releaseNotesTitle)
    }
}
