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

    public static func isEnabled(arguments: [String]) -> Bool {
        isOnByDefault || arguments.contains(launchArgument)
    }
}
