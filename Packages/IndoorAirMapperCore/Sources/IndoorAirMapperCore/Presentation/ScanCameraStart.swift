import Foundation

/// Task 89 (the owner's build 96 scan, 2026-11-24: "please add a loading indicator when the camera loads for the first time
/// till it loads"): the iPad's log showed 7.3 s from the capture phase to RoomPlan's "started", a black screen with
/// nothing said. A spinner with this line stays over the capture until RoomPlan says the capture is running.
public enum ScanCameraStart {
    public static let text = "Starting the camera"

    public static func showsSpinner(isCapturing: Bool, captureHasStarted: Bool) -> Bool {
        isCapturing && !captureHasStarted
    }
}
