import Foundation
import IndoorAirMapperCore

// TEMPORARY, build branch only. Task 10 removed this function from the package and is moving
// the session manager to `CameraLiveness`; that app-side change is not committed yet.
// Delete this file when the next task-10 commit is merged.
extension TrackingCondition {
    /// The condition that the newest frame reports, or "not available" when that frame is
    /// old, because the camera delivers none.
    static func observed(_ reported: TrackingCondition, secondsSinceNewestFrame: TimeInterval) -> TrackingCondition {
        secondsSinceNewestFrame > CameraLiveness.stoppedAfterSeconds ? .notAvailable : reported
    }
}
