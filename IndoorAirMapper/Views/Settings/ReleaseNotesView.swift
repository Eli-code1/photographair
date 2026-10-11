import IndoorAirMapperCore
import SwiftUI

/// Task 69: what changed in each build, newest first, one tap from Settings > About. Plain text,
/// read from Resources/ReleaseNotes.json (the controller adds an entry per build).
struct ReleaseNotesView: View {
    private let notes = ReleaseNotesView.load()

    var body: some View {
        List {
            ForEach(notes?.entries ?? [], id: \.build) { entry in
                Section {
                    ForEach(Array(entry.lines.enumerated()), id: \.offset) { _, line in
                        Label {
                            Text(line)
                        } icon: {
                            Text("\u{2022}").foregroundStyle(.secondary)
                        }
                        .labelStyle(BulletLabelStyle())
                    }
                } header: {
                    Text(entry.header)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .textCase(nil)
                        .accessibilityIdentifier("releaseNotes.header.\(entry.build)")
                }
                .accessibilityIdentifier("releaseNotes.entry.\(entry.build)")
            }
        }
        .accessibilityIdentifier("releaseNotes.list")
        .navigationTitle(ReleaseNotesText.title)
    }

    static func load() -> ReleaseNotes? {
        Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? ReleaseNotes(data: $0) }
    }
}

private struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}
