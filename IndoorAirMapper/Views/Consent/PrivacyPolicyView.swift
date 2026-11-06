import IndoorAirMapperCore
import SwiftUI

/// The full privacy policy, read from Resources/PrivacyPolicy.md (the same text as
/// docs/PRIVACY-POLICY.md; a package test holds them equal). Opened from the consent screen and
/// from Settings, About.
struct PrivacyPolicyView: View {
    private let blocks = PrivacyPolicyFile.load().map(PrivacyPolicyDocument.blocks(of:))

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let blocks {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        view(of: block)
                    }
                } else {
                    Text(ConsentText.policyUnreadable)
                        .accessibilityIdentifier("privacyPolicy.unreadable")
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        // Build 82 (the owner): the same background as Acknowledgements and the other Settings pages, which are
        // lists with their text on the grouped background.
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityIdentifier("privacyPolicy.scroll")
        .navigationTitle(ConsentText.policyRow)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func view(of block: PrivacyPolicyDocument.Block) -> some View {
        switch block {
        case .title(let text):
            Text(text).font(.largeTitle.bold())
        case .heading(let text):
            Text(text).font(.title3.bold()).padding(.top, 12)
        case .paragraph(let text):
            Text(text)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\u{2022}").foregroundStyle(.secondary)
                Text(text)
            }
        case .tableRow(let cells):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                    Text(cell)
                        .font(index == 0 ? .subheadline.bold() : .subheadline)
                        .foregroundStyle(index == 0 ? .primary : .secondary)
                }
            }
            .padding(.vertical, 2)
        case .marked(let text):
            Text(text)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                .accessibilityIdentifier(text.hasPrefix("DRAFT") ? "privacyPolicy.draftNotice" : "privacyPolicy.ownerLine")
        }
    }
}

/// The policy text in the app's bundle.
enum PrivacyPolicyFile {
    static func load() -> String? {
        Bundle.main.url(forResource: "PrivacyPolicy", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
