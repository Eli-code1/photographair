import Foundation

/// Whether a build opens the camera-only test (no LiDAR) instead of the ordinary app. Only debug builds carry the test.
/// It opens from the home screen on a real device without LiDAR (the iPhone it was made for), or anywhere with the
/// `-rgbPrototype` launch setting. UI tests and the simulator get the ordinary app, and so does an iPad with LiDAR.
public enum CameraOnlyTestLaunch {
    public static let argument = "-rgbPrototype"

    public static func opens(isDebugBuild: Bool, arguments: [String], hasLiDAR: Bool, isSimulator: Bool) -> Bool {
        guard isDebugBuild else { return false }
        if arguments.contains(where: { $0.hasPrefix("-uiTesting") }) { return false }
        if arguments.contains(argument) { return true }
        return !isSimulator && !hasLiDAR
    }
}
