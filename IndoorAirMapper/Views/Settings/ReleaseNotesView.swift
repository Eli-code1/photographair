import IndoorAirMapperCore
import SwiftUI

/// Task 78, rebuilt in task b85 like the App Store's Version History: a plain list, one block per build
/// (newest first), "Build N" on the left and the date on the right, the build's title under it, then its
/// lines as a bulleted list with a hanging indent. No pictures: the What's New card shows those.
struct ReleaseNotesView: View {
    private let notes = ReleaseNotesFile.load()

    /// The readable column on the iPad.
    private static let columnMaxWidth: CGFloat = 640

    var body: some View {
        List {
            ForEach(notes?.entries ?? [], id: \.build) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    // The divider sits in the column, so it is as wide as the text and not the whole screen.
                    if entry.build != notes?.entries.first?.build {
                        Divider().padding(.bottom, 14)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(SettingsText.releaseNotesBuildLabel(build: entry.build)).font(.headline)
                        Spacer(minLength: 12)
                        Text(entry.longDate).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(entry.title).font(.body.weight(.semibold))
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(entry.lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\u{2022}").foregroundStyle(.secondary)
                                Text(line).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: Self.columnMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("releaseNotes.entry.\(entry.build)")
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("releaseNotes.list")
        .navigationTitle(SettingsText.releaseNotesTitle)
    }
}
