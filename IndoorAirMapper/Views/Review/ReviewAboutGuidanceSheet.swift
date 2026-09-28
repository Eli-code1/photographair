import SwiftUI
import IndoorAirMapperCore

/// "About this guidance": the ten principles in short form, and the guidance's name and version,
/// all read from the package's guidance table.
struct ReviewAboutGuidanceSheet: View {
    let guidance: PlacementGuidance
    let note: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(guidance.nameAndVersion)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("review.about.version")
                }
                Section("The principles") {
                    ForEach(guidance.about) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(entry.principle.rawValue). \(entry.title)").font(.headline)
                            Text(entry.text)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("review.about.principle.\(entry.principle.rawValue)")
                    }
                }
                Section("Which way it faces") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("11. Which way the sampler faces").font(.headline)
                        Text(guidance.facingAboutText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("review.about.facing")
                }
                Section {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("review.about")
            .navigationTitle("About This Guidance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("review.about.done")
                }
            }
        }
    }
}
