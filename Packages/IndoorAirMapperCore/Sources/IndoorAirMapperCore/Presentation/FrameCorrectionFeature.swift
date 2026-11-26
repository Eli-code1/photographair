import Foundation

/// The switch for "put the frame back".
///
/// It is OFF. With it off, a position check that finds the frame off says what it found and
/// the user is told, and nothing moves the frame but the marker. It stays off until the walk
/// test has shown on the device that a correction with a turn lands where it should:
/// `setWorldOrigin` with a turn in it has never run on a device in this project.
public enum FrameCorrectionFeature {
    public static let isOnByDefault = false
    /// The launch argument that switches it on.
    public static let launchArgument = "-putFrameBack"

    /// Audit APP-5: only a debug build reads the launch argument (the self test's). A TestFlight build has the default.
    public static func isEnabled(arguments: [String], isDebugBuild: Bool) -> Bool {
        isOnByDefault || (isDebugBuild && arguments.contains(launchArgument))
    }

    /// Task 110: a come back puts the frame back within the tight limits of `ComeBackCorrection`
    /// (at most 30 cm and 5 degrees), from the samples of the settle, and the check that follows
    /// confirms it on fresh views or it is taken back. On by default; this launch argument
    /// switches it off in a debug build, to compare.
    public static let comeBackLaunchArgumentOff = "-noComeBackCorrection"

    public static func isEnabledForComeBacks(arguments: [String], isDebugBuild: Bool) -> Bool {
        !(isDebugBuild && arguments.contains(comeBackLaunchArgumentOff))
    }
}
