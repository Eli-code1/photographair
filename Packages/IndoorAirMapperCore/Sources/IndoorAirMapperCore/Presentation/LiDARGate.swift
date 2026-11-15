import Foundation

/// Build 84: PhotographAir runs only on devices with the LiDAR scanner. The store has no switch for
/// LiDAR (`UIRequiredDeviceCapabilities` has no such key), so the app decides at launch which
/// screen to open to. The simulator has no LiDAR and always opens the app, so the tests and the
/// simulator walk keep working; `forcedNoLiDAR` (a testing switch) shows the other screen there.
public enum LiDARGate {
    public enum FirstScreen: Equatable, Sendable {
        case projects
        case needsLiDAR
    }

    public static func firstScreen(hasLiDAR: Bool, isSimulator: Bool, forcedNoLiDAR: Bool) -> FirstScreen {
        if forcedNoLiDAR { return .needsLiDAR }
        if isSimulator { return .projects }
        return hasLiDAR ? .projects : .needsLiDAR
    }

    public static let title = "\(AppIdentity.screenName) needs LiDAR"
    public static let line = "Scanning rooms needs the LiDAR scanner on an iPad Pro or an iPhone Pro model. This device doesn't have one."

    /// Task b100: a device without LiDAR can still see the app's screens, on the demo room.
    public static let demoButton = "Look at the Demo Room"
}
