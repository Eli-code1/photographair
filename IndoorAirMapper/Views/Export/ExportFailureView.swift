import SwiftUI
import IndoorAirMapperCore

/// Shown when an export fails (spec §81, §140). `message` already carries the failure sentence, the
/// validation details when there are any, and "Your project is still saved." (it comes straight from
/// `ExportError.localizedDescription`), so this view adds only the one thing that text cannot
/// provide: a button to act on. `details` is carried by `ExportFlowState.failed` for anything that
/// later wants the validation failures as a structured list; this view does not repeat them since
/// `message` already reads them out in full.
struct ExportFailureView: View {
    let message: String
    let details: [String]
    let retry: () -> Void

    var body: some View {
        // Task b106: a grouped list like the finished export and every other screen, so the grey background and the
        // margins match: the message as a plain line on the background, and Try Export Again as the one white row.
        List {
            Section {
                // Task b80 (item 16): warnings never frighten, so a grey mark, as the scan's notes have, not a
                // large red triangle. The project is still saved and the export can be tried again.
                Label {
                    Text(message)
                        .accessibilityIdentifier("export.errorMessage")
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .plainLine()
            }
            Section {
                Button("Try Export Again", systemImage: "arrow.clockwise", action: retry)
                    .accessibilityIdentifier("export.retryButton")
            }
        }
        .listSectionSpacing(.compact)
    }
}
