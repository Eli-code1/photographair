import SwiftUI
import AVFoundation
import ARKit
import UIKit
import IndoorAirMapperCore

/// The field readiness checklist of spec §136, reached from Settings so a researcher can confirm
/// the iPad is ready before walking into a site. All the deciding logic (thresholds, wording, which
/// state) lives in the package's `SystemStatusEvaluator`; this view only gathers the raw values the
/// package cannot see (permission APIs, ARKit capability checks, a filesystem probe).
struct SystemStatusView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var rows: [SystemStatusRow] = []

    var body: some View {
        List(rows) { row in
            SystemStatusRowView(row: row, onOpenSettings: openSettings)
                .plainLine()
        }
        .accessibilityIdentifier("systemStatus.list")
        .navigationTitle("System Status")
        .task { rows = Self.evaluate(environment: environment) }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private static func evaluate(environment: AppEnvironment) -> [SystemStatusRow] {
        let input = SystemStatusInput(
            isLiDARSupported: environment.isLiDARSupported,
            cameraPermission: CameraPermissionState(AVCaptureDevice.authorizationStatus(for: .video)),
            sceneReconstructionSupported: ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification),
            freeBytes: freeBytes(),
            storageWritable: storageWritable(environment: environment),
            storageWarning: environment.storageWarning,
            automaticHVACEnabled: environment.featureFlags.automaticHVACDetection,
            airflowEnabled: environment.featureFlags.qualitativeAirflow,
            ventTypeSuggestionDetail: environment.ventTypeSuggestions.availabilityDescription
        )
        return SystemStatusEvaluator.evaluate(input)
    }

    /// The app's own home directory stands for "the app's data volume": on a device with multiple
    /// volumes this is the one a full disk actually blocks writes on.
    private static func freeBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        return try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    /// The in-memory UI testing store has no root directory to probe, so it reports its own state
    /// without touching disk (spec §136 test note).
    private static func storageWritable(environment: AppEnvironment) -> StorageWritableState {
        guard !(environment.projectStore is InMemoryProjectStore) else { return .inMemoryTesting }
        guard let root = try? ProjectStore.defaultRootDirectory() else { return .notWritable }
        let probeURL = root.appendingPathComponent(".write-probe")
        do {
            try Data("probe".utf8).write(to: probeURL)
            try FileManager.default.removeItem(at: probeURL)
            return .writable
        } catch {
            return .notWritable
        }
    }
}

private extension CameraPermissionState {
    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .authorized
        case .notDetermined: self = .notDetermined
        case .denied: self = .denied
        case .restricted: self = .restricted
        @unknown default: self = .restricted
        }
    }
}

private struct SystemStatusRowView: View {
    let row: SystemStatusRow
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Task 141: the title and the line under it say the state; the sign is for the eye.
            icon
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.headline)
                Text(row.detail).font(.subheadline).foregroundStyle(.secondary)
                if row.showsOpenSettingsAction {
                    Button("Open Settings", action: onOpenSettings)
                        .accessibilityIdentifier("systemStatus.openSettingsButton")
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("systemStatus.row.\(row.id)")
    }

    @ViewBuilder
    private var icon: some View {
        switch row.level {
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warning:
            // Nothing that must be acted on now (`SystemStatusRow.messageKind`): no warning sign.
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        case .critical:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}
