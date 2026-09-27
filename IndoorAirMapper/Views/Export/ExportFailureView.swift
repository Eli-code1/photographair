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
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.red)
            Text(message)
                .accessibilityIdentifier("export.errorMessage")
            Button("Try Export Again", action: retry)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("export.retryButton")
        }
        .padding()
    }
}
