import IndoorAirMapperCore
import SwiftUI

/// Task 52, point 5: the duties of the Apple Machine Learning Research Model License, one tap
/// from Settings: the attribution notice, the agreement in full, and the MIT notice of Apple's
/// MobileCLIP code. Plain text; the two license files are read from the app as they are.
/// Build 83: laid out like the privacy policy and Release Notes (`ReadingPage`).
struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ReadingPage.spacing) {
                heading(AcknowledgementsText.modelSection)
                Text(AcknowledgementsText.modelNotice)
                    .accessibilityIdentifier("acknowledgements.modelNotice")
                Text(AcknowledgementsText.modelUse)
                    .foregroundStyle(.secondary)
                licenseText("MobileCLIP-LICENSE_MODELS")
                    .accessibilityIdentifier("acknowledgements.modelLicense")

                // Task 84a: the CAiMIRA model, ported into the app (docs/CAIMIRA.md).
                heading(AcknowledgementsText.caimiraSection)
                Text(AcknowledgementsText.caimiraNotice)
                    .accessibilityIdentifier("acknowledgements.caimiraNotice")
                Text(AcknowledgementsText.caimiraUse)
                    .foregroundStyle(.secondary)
                // Task b100 (N1): the license text, with CERN's own line first (Apache 4(a)).
                licenseText(AcknowledgementsText.caimiraLicenseFile)
                    .accessibilityIdentifier("acknowledgements.caimiraLicense")

                heading(AcknowledgementsText.codeSection)
                Text(AcknowledgementsText.codeUse)
                    .foregroundStyle(.secondary)
                licenseText("MobileCLIP-LICENSE")
                    .accessibilityIdentifier("acknowledgements.codeLicense")

                // Build 87: whose names the screens use, and that the app is none of theirs.
                heading(AcknowledgementsText.trademarksSection)
                Text(AcknowledgementsText.trademarksNotice)
                    .accessibilityIdentifier("acknowledgements.trademarks")
                Text(AcknowledgementsText.trademarksUse)
                    .foregroundStyle(.secondary)
            }
            .readingPageColumn()
            .padding(ReadingPage.padding)
        }
        .readingPageBackground()
        .navigationTitle(AcknowledgementsText.title)
    }

    /// The same heading as the privacy policy's.
    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.title3.bold())
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
    }

    private func licenseText(_ name: String) -> some View {
        let text = Bundle.main.url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return Text(text ?? AcknowledgementsText.licenseUnreadable)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
    }
}
