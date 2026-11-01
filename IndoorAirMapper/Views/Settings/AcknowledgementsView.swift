import IndoorAirMapperCore
import SwiftUI

/// Task 52, point 5: the duties of the Apple Machine Learning Research Model License, one tap
/// from Settings: the attribution notice, the agreement in full, and the MIT notice of Apple's
/// MobileCLIP code. Plain text; the two license files are read from the app as they are.
struct AcknowledgementsView: View {
    var body: some View {
        List {
            // Text to read, nothing to tap: on the screen's background.
            Section(AcknowledgementsText.modelSection) {
                Group {
                    Text(AcknowledgementsText.modelNotice)
                        .accessibilityIdentifier("acknowledgements.modelNotice")
                    Text(AcknowledgementsText.modelUse)
                        .foregroundStyle(.secondary)
                    licenseText("MobileCLIP-LICENSE_MODELS")
                        .accessibilityIdentifier("acknowledgements.modelLicense")
                }
                .plainLine()
            }
            // Task 84a: the CAiMIRA model, ported into the app (docs/CAIMIRA.md).
            Section(AcknowledgementsText.caimiraSection) {
                Group {
                    Text(AcknowledgementsText.caimiraNotice)
                        .accessibilityIdentifier("acknowledgements.caimiraNotice")
                    Text(AcknowledgementsText.caimiraUse)
                        .foregroundStyle(.secondary)
                }
                .plainLine()
            }
            Section(AcknowledgementsText.codeSection) {
                Group {
                    Text(AcknowledgementsText.codeUse)
                        .foregroundStyle(.secondary)
                    licenseText("MobileCLIP-LICENSE")
                        .accessibilityIdentifier("acknowledgements.codeLicense")
                }
                .plainLine()
            }
        }
        .navigationTitle(AcknowledgementsText.title)
    }

    private func licenseText(_ name: String) -> some View {
        let text = Bundle.main.url(forResource: name, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        return Text(text ?? AcknowledgementsText.licenseUnreadable)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
    }
}
