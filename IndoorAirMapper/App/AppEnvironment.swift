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

    // MARK: - Task 11 additions
    /// A settable service rather than a hard-coded call, so a test or preview can swap the estimator (spec §85).
    @ObservationIgnored var airflowEstimator: any AirflowEstimating = QualitativeAirflowEstimator()
    // MARK: - End Task 11 additions

    /// Nil for test environments, so toggling a flag in a UI test never changes the real settings.
    @ObservationIgnored private var featureFlagStorage: FeatureFlagStorage?

    init(projectStore: any ProjectStoring, featureFlags: FeatureFlags, isLiDARSupported: Bool) {
        self.projectStore = projectStore
        self.featureFlags = featureFlags
        self.isLiDARSupported = isLiDARSupported
    }

    static func live() -> AppEnvironment {
        let storage = FeatureFlagStorage()
        // TODO(controller): swap InMemoryProjectStore for the on-disk ProjectStore after the Task 2 merge.
        let store: any ProjectStoring = InMemoryProjectStore()
        let environment = AppEnvironment(
            projectStore: store,
            featureFlags: storage.load(),
            isLiDARSupported: DeviceCapability.isLiDARSupported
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
