import IndoorAirMapperCore
import SwiftUI

/// Task 70, restyled in task b85: the card shown once on the projects screen on the first launch of a
/// new build, in the pattern of Apple's own What's New screens. A two line title, then one row per
/// highlight (an SF Symbol in the accent color, the title and the text, left aligned), and a Continue
/// button that stays at the bottom while the rows scroll. No pictures.
struct WhatsNewView: View {
    let highlights: [ReleaseNoteHighlight]
    let onContinue: () -> Void

    /// The column of rows and the button is at most this wide, centered in the sheet.
    static let columnMaxWidth: CGFloat = 480
    static let symbolWidth: CGFloat = 46

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 2) {
                        Text(ReleaseNotesText.whatsNewLead)
                        Text(ReleaseNotesText.whatsNewName).foregroundStyle(Color.accentColor)
                    }
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ReleaseNotesText.whatsNewTitle)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("whatsNew.title")
                    .padding(.top, 48)
                    .padding(.bottom, 40)

                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(Array(highlights.enumerated()), id: \.offset) { index, highlight in
                            HStack(alignment: .top, spacing: 16) {
                                Image(systemName: highlight.symbolName)
                                    .font(.title)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: Self.symbolWidth)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(highlight.title).font(.headline)
                                    Text(highlight.text)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("whatsNew.highlight.\(index)")
                        }
                    }
                    .frame(maxWidth: Self.columnMaxWidth, alignment: .leading)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
            }
            Button(action: onContinue) {
                Text(ReleaseNotesText.continueButton)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(maxWidth: Self.columnMaxWidth)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .accessibilityIdentifier("whatsNew.continue")
        }
        .interactiveDismissDisabled()
    }
}

/// Task 69: the release notes, read from Resources/ReleaseNotes.json (the controller adds an
/// entry per build). Only the What's New card reads them since design batch E.
enum ReleaseNotesFile {
    static func load() -> ReleaseNotes? {
        Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? ReleaseNotes(data: $0) }
    }
}
