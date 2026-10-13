import IndoorAirMapperCore
import SwiftUI

/// Shown before every scan. Design batch B: three short lines with symbols
/// (`ScanGuidanceText`); the hints during the scan say the rest when it matters.
struct ScanGuidanceView: View {
    /// Shown under the lines, for example that the new scan replaces the current one.
    var note: String?
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            VStack(alignment: .leading, spacing: 20) {
                Text(ScanGuidanceText.title)
                    .font(.title2.bold())
                ForEach(ScanGuidanceText.lines, id: \.text) { line in
                    Label {
                        Text(line.text)
                    } icon: {
                        Image(systemName: line.symbolName)
                            .foregroundStyle(.tint)
                            .frame(width: 32)
                    }
                    .font(.body)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("scan.guidanceText")

            if let note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("scan.guidanceNote")
            }

            VStack(spacing: 12) {
                Button("Start", action: onStart)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("scan.startButton")
                Button("Cancel", role: .cancel, action: onCancel)
                    .accessibilityIdentifier("scan.guidanceCancelButton")
            }
        }
        .padding(32)
        .frame(maxWidth: 520)
    }
}

#Preview {
    ScanGuidanceView(onStart: {}, onCancel: {})
}
