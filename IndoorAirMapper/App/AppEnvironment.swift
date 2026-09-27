// PROVISIONAL: replaced by Task 8's AppEnvironment at merge.
// Only the two blocks marked "Task 10 additions" are final. Paste them into Task 8's file.

import Foundation
import IndoorAirMapperCore
import Observation

@MainActor
@Observable
final class AppEnvironment {
    let projectStore: any ProjectStoring
    var featureFlags: FeatureFlags
    let isLiDARSupported: Bool

    // MARK: - Task 10 additions (properties)
    /// Owns the only ARSession in the app (spec §7).
    let arSessionManager: ARSessionManager
    let raycaster: any Raycasting
    let hvacPipeline: HVACDetectionPipeline
    // MARK: - End of Task 10 additions (properties)

    init(projectStore: any ProjectStoring, featureFlags: FeatureFlags, isLiDARSupported: Bool) {
        self.projectStore = projectStore
        self.featureFlags = featureFlags
        self.isLiDARSupported = isLiDARSupported

        // MARK: - Task 10 additions (initializer)
        // Creating the ARSession does not start the camera. It starts when a scan starts.
        let sessionManager = ARSessionManager()
        arSessionManager = sessionManager
        raycaster = RaycastService(sessionManager: sessionManager)
        hvacPipeline = HVACDetectionPipeline()
        // MARK: - End of Task 10 additions (initializer)
    }

    static func live() -> AppEnvironment {
        AppEnvironment(
            projectStore: InMemoryProjectStore(),
            featureFlags: .defaults,
            isLiDARSupported: ARSessionManager.isLiDARSupported
        )
    }

    static func forLaunchArguments(_ arguments: [String]) -> AppEnvironment {
        live()
    }
}
