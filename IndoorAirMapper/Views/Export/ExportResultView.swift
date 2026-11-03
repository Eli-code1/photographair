import SwiftUI
import IndoorAirMapperCore

/// The finished, validated archive: what got checked, its name and size, and the way to hand it off
/// (spec §80, §81, §133).
struct ExportResultView: View {
    let result: ExportResult
    let archiveSizeBytes: Int

    /// Task b80 (item 23): a grouped list like every other screen, so its margins and grey background
    /// match: the file's name and size, the checks as plain lines, and Share as a white row.
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.archiveFileName)
                        .accessibilityIdentifier("export.archiveName")
                    Text(ExportSummaryFormatter.fileSize(archiveSizeBytes))
                        .detailLine()
                }
                .plainLine()
            }
            Section {
                // Design batch E (review D, K3): "Checked" and the checks one tap away; no heading.
                ExportChecklistView(checks: result.report.checks)
                    .plainLine()
            }
            Section {
                ShareLink(item: result.archiveURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("export.shareButton")
            }
        }
        .listSectionSpacing(.compact)
    }
}
