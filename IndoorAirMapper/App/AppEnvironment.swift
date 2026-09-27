import Foundation
import Observation
import IndoorAirMapperCore

enum LaunchArgument {
    /// Starts with a fresh in-memory store so UI tests never see or change real projects.
    static let uiTestingInMemoryStore = "-uiTestingInMemoryStore"
    static let seedDemoProject = "-seedDemoProject"
}

/// The services every screen reads from `@Environment(AppEnvironment.self)` (spec §85).
@MainActor @Observable final class AppEnvironment {
    let projectStore: any ProjectStoring
    var featureFlags: FeatureFlags {
        didSet { featureFlagStorage?.save(featureFlags) }
    }
    let isLiDARSupported: Bool

    /// Set when the on-disk store could not be opened and the app fell back to memory only.
    /// Screens must show this to the user: work done in that state is lost when the app closes.
    let storageWarning: String?

    /// Nil for test environments, so toggling a flag in a UI test never changes the real settings.
    @ObservationIgnored private var featureFlagStorage: FeatureFlagStorage?

    // MARK: - Task 14 additions
    let exportService: any ProjectExporting

    /// `<Caches>/Exports`, shared by `live()` and the in-memory UI-testing environment so a produced
    /// archive always lands in the same place regardless of which store backs the app.
    private static func exportsDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("Exports", isDirectory: true)
    }

    private static func currentAppVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }
    // MARK: - End Task 14 additions

    init(
        projectStore: any ProjectStoring,
        featureFlags: FeatureFlags,
        isLiDARSupported: Bool,
        storageWarning: String? = nil,
        exportService: any ProjectExporting = ExportService(store: InMemoryProjectStore(), outputDirectory: FileManager.default.temporaryDirectory, appVersion: "unknown")
    ) {
        self.projectStore = projectStore
        self.featureFlags = featureFlags
        self.isLiDARSupported = isLiDARSupported
        self.storageWarning = storageWarning
        self.exportService = exportService
    }

    static func live() -> AppEnvironment {
        let storage = FeatureFlagStorage()
        // Exactly one ProjectStore may exist per root directory: a second instance would
        // clean up the first one's temporary files while it is still writing.
        let store: any ProjectStoring
        let storageWarning: String?
        do {
            store = ProjectStore(rootDirectory: try ProjectStore.defaultRootDirectory())
            storageWarning = nil
        } catch {
            AppLog.persistence.error("Project storage could not be opened. Falling back to memory only.")
            store = InMemoryProjectStore()
            storageWarning = "Project storage could not be opened. Anything you create now will be lost when the app closes. Free up storage space, then restart the app."
        }
        let environment = AppEnvironment(
            projectStore: store,
            featureFlags: storage.load(),
            isLiDARSupported: DeviceCapability.isLiDARSupported,
            storageWarning: storageWarning,
            exportService: ExportService(store: store, outputDirectory: exportsDirectory(), appVersion: currentAppVersion())
        )
        environment.featureFlagStorage = storage
        return environment
    }

    static func forLaunchArguments(_ arguments: [String]) -> AppEnvironment {
        guard arguments.contains(LaunchArgument.uiTestingInMemoryStore) else { return live() }
        let store = InMemoryProjectStore()
        return AppEnvironment(
            projectStore: store,
            featureFlags: .defaults,
            isLiDARSupported: DeviceCapability.isLiDARSupported,
            exportService: ExportService(store: store, outputDirectory: exportsDirectory(), appVersion: currentAppVersion())
        )
    }
}
