import SwiftUI
import IndoorAirMapperCore

/// What a device without the LiDAR scanner opens to (build 84). Nothing to tap: the app is for
/// LiDAR devices only (`LiDARGate`, `AppMessage.deviceNeedsLiDAR`).
struct NeedsLiDARView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "ipad.landscape")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(LiDARGate.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("needsLiDAR.title")
            Text(LiDARGate.line)
                .font(.body)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)
                .accessibilityIdentifier("needsLiDAR.line")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("needsLiDAR.screen")
    }
}
