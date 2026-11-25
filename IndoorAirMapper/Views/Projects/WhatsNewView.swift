import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Task 70: the card shown once on the projects screen on the first launch of a new build. The
/// highlights of the build, one under the other, each with its picture, title and text. Design
/// batch E (review D, B3, B4): each picture is a crop of the one control that changed, shown at its
/// own size (at most 440 points wide, and never wider than the screen: task 85, the iPhone) so its
/// words can be read; the Release Notes page and its link are gone.
struct WhatsNewView: View {
    let highlights: [ReleaseNoteHighlight]
    let onContinue: () -> Void

    /// The pictures are cropped at 2x from the simulator's screenshots, at most 880 pixels wide.
    static let pictureMaxWidth: CGFloat = 440

    /// A picture at its own size in points, never wider than `pictureMaxWidth`, so it is not blown up.
    static func pictureWidth(_ name: String) -> CGFloat {
        min(UIImage(named: name)?.size.width ?? 280, pictureMaxWidth)
    }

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
                                .frame(maxWidth: Self.pictureWidth(highlight.image))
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
            // A second build's highlights sit below the first: the bar shows there is more to scroll to.
            .scrollIndicatorsFlash(onAppear: true)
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
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .interactiveDismissDisabled()
    }
}

/// Task 69: the release notes, read from Resources/ReleaseNotes.json (the controller adds an
/// entry per build). The What's new card reads them, and since task 78 the Release notes page of Settings, About.
enum ReleaseNotesFile {
    static func load() -> ReleaseNotes? {
        Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? ReleaseNotes(data: $0) }
    }
}
