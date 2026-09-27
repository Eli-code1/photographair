import SwiftUI
import IndoorAirMapperCore

/// Shown when an export throws (spec §81, §140). `error.localizedDescription` already carries the
/// failure sentence, the validation details when there are any, and "Your project is still saved.",
/// so this view adds only the one thing that text cannot provide: a button to act on.
struct ExportFailureView: View {
    let error: ExportError
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.red)
            Text(error.localizedDescription)
                .accessibilityIdentifier("export.errorMessage")
            Button("Try Export Again", action: retry)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("export.retryButton")
        }
        .padding()
    }
}
