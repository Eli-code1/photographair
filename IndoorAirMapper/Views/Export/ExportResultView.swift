import SwiftUI
import IndoorAirMapperCore

/// The finished, validated archive: what got checked, its name and size, and the way to hand it off
/// (spec §80, §81, §133).
struct ExportResultView: View {
    let result: ExportResult
    let archiveSizeBytes: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.archiveFileName)
                        .font(.headline)
                        .accessibilityIdentifier("export.archiveName")
                    Text(ExportSummaryFormatter.fileSize(archiveSizeBytes))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Validation")
                        .font(.headline)
                    ExportChecklistView(checks: result.report.checks)
                }

                ShareLink(item: result.archiveURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("export.shareButton")
            }
            .padding()
        }
    }
}
