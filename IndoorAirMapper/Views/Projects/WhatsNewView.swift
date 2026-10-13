import IndoorAirMapperCore
import SwiftUI

/// Task 70: the card shown once on the projects screen on the first launch of a new build. The
/// highlights of the build, one under the other, each with its picture, title and text. Design
/// batch E (review D, B4): the Release Notes page and its link are gone.
struct WhatsNewView: View {
    let highlights: [ReleaseNoteHighlight]
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    Text(ReleaseNotesText.whatsNewTitle)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("whatsNew.title")
                    ForEach(Array(highlights.enumerated()), id: \.offset) { index, highlight in
                        VStack(spacing: 10) {
                            Image(highlight.image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 280)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35), lineWidth: 0.5))
                                .accessibilityHidden(true)
                            Text(highlight.title)
                                .font(.title3.bold())
                                .multilineTextAlignment(.center)
                            Text(highlight.text)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 440)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("whatsNew.highlight.\(index)")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 12) {
                Button(action: onContinue) {
                    Text(ReleaseNotesText.continueButton)
                        .font(.headline)
                        .frame(maxWidth: 440)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("whatsNew.continue")
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .interactiveDismissDisabled()
    }
}

/// Task 69: the release notes, read from Resources/ReleaseNotes.json (the controller adds an
/// entry per build). Only the What's new card reads them since design batch E.
enum ReleaseNotesFile {
    static func load() -> ReleaseNotes? {
        Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? ReleaseNotes(data: $0) }
    }
}
