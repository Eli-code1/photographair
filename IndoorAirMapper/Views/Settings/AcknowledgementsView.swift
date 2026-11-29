import IndoorAirMapperCore
import SwiftUI

/// The notices of what the app is built on, one tap from Settings: the CAiMIRA port with its license,
/// and the trademarks. Plain text; the license file is read from the app as it is. Build 83: laid out
/// like the privacy policy and Release Notes (`ReadingPage`). Task b104: the image model's sections went
/// with the model.
struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ReadingPage.spacing) {
                // Task 84a: the CAiMIRA model, ported into the app (docs/CAIMIRA.md).
                heading(AcknowledgementsText.caimiraSection)
                Text(AcknowledgementsText.caimiraNotice)
                    .accessibilityIdentifier("acknowledgements.caimiraNotice")
                Text(AcknowledgementsText.caimiraUse)
                    .foregroundStyle(.secondary)
                // Task b100 (N1): the license text, with CERN's own line first (Apache 4(a)).
                licenseText(AcknowledgementsText.caimiraLicenseFile)
                    .accessibilityIdentifier("acknowledgements.caimiraLicense")

                // Audit REV-8, the owner's choice: the two RF-DETR models, with RF-DETR's own license file.
                heading(AcknowledgementsText.rfdetrSection)
                Text(AcknowledgementsText.rfdetrNotice)
                    .accessibilityIdentifier("acknowledgements.rfdetrNotice")
                Text(AcknowledgementsText.rfdetrPictures)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("acknowledgements.rfdetrPictures")
                licenseText(AcknowledgementsText.rfdetrLicenseFile)
                    .accessibilityIdentifier("acknowledgements.rfdetrLicense")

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
        LicenseParagraphs(fileName: name)
    }
}

/// The owner, 2026-11-18: a license in paragraphs in the page's own font, not a terminal's 80-column lines that broke
/// in two on the screen. The words are the file's, unchanged. Build 105: shared with the CAiMIRA License page.
struct LicenseParagraphs: View {
    let fileName: String

    var body: some View {
        let text = Bundle.main.url(forResource: fileName, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let paragraphs = text.map(AcknowledgementsText.paragraphs(of:)) ?? [AcknowledgementsText.licenseUnreadable]
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .textSelection(.enabled)
    }
}
