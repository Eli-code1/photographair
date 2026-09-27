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

    // MARK: - Task 11 additions
    /// A settable service rather than a hard-coded call, so a test or preview can swap the estimator (spec §85).
    @ObservationIgnored var airflowEstimator: any AirflowEstimating = AppEnvironment.makeAirflowEstimator(arguments: ProcessInfo.processInfo.arguments)

    /// `-forceAirflowFailure` (DEBUG builds only) swaps in an estimator that always throws, so UI
    /// tests can check that a failed estimate hides airflow and leaves the review working (spec §134).
    private static func makeAirflowEstimator(arguments: [String]) -> any AirflowEstimating {
        #if DEBUG
        if arguments.contains(FailingAirflowEstimator.launchArgument) { return FailingAirflowEstimator() }
        #endif
        return QualitativeAirflowEstimator()
    }
    // MARK: - End Task 11 additions

    /// Nil for test environments, so toggling a flag in a UI test never changes the real settings.
    @ObservationIgnored private var featureFlagStorage: FeatureFlagStorage?

    init(
        projectStore: any ProjectStoring,
        featureFlags: FeatureFlags,
        isLiDARSupported: Bool,
        storageWarning: String? = nil
    ) {
        self.projectStore = projectStore
        self.featureFlags = featureFlags
        self.isLiDARSupported = isLiDARSupported
        self.storageWarning = storageWarning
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
            storageWarning: storageWarning
        )
        environment.featureFlagStorage = storage
        return environment
    }

    static func forLaunchArguments(_ arguments: [String]) -> AppEnvironment {
        guard arguments.contains(LaunchArgument.uiTestingInMemoryStore) else { return live() }
        return AppEnvironment(
            projectStore: InMemoryProjectStore(),
            featureFlags: .defaults,
            isLiDARSupported: DeviceCapability.isLiDARSupported
        )
    }
}
