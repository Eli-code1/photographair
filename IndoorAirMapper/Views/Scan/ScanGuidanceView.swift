import SwiftUI

/// Shown before every scan (spec §14). The HVAC line matters because automatic HVAC recognition
/// partly relies on the camera image, not only on LiDAR.
struct ScanGuidanceView: View {
    static let heading = "For best results:"
    static let tips = [
        "Walk around the entire room.",
        "Capture every wall.",
        "Point toward both the floor and ceiling.",
        "Scan doors and windows.",
        "Walk around major furniture when possible.",
        "Slowly view each visible HVAC vent.",
        "Keep the iPad moving smoothly.",
        "Keep the room reasonably well lit.",
    ]

    /// Shown under the tips, for example that the new scan replaces the current one.
    var note: String?
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            VStack(alignment: .leading, spacing: 16) {
                Text(Self.heading)
                    .font(.title2.bold())
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Self.tips, id: \.self) { tip in
                        Text("• \(tip)")
                            .font(.body)
                    }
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
