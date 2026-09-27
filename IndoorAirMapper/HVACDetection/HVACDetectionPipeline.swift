import Foundation
import IndoorAirMapperCore
import Observation

/// Finds possible HVAC features in camera frames while the AR session runs.
///
/// Stub from Task 10: it records which room it was started for and never produces candidates.
/// Task 13 replaces the body with the Vision based detector, which polls the shared ARSession
/// for frames (design decision D3).
@MainActor
@Observable
final class HVACDetectionPipeline {
    private(set) var stableCandidates: [HVACCandidate] = []
    private(set) var isRunning = false

    func start(projectID: UUID, roomID: UUID) {
        stableCandidates = []
        isRunning = true
        AppLog.hvac.info("HVAC detection requested for room \(roomID.uuidString, privacy: .public). Automatic detection is not built yet.")
    }

    func stop() {
        isRunning = false
    }
}
