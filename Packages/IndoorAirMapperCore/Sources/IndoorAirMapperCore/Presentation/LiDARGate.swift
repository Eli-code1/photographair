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

    public static let title = "\(AppIdentity.screenName) Needs LiDAR"
    public static let line = "Scanning rooms needs the LiDAR scanner on an iPad Pro or an iPhone Pro model. This device doesn't have one."

    /// Task b100: a device without LiDAR can still see the app's screens, on the demo room.
    public static let demoButton = "Look at the Demo Room"
    /// Under the button when the demo room couldn't be opened (`AppMessage.deviceNeedsLiDARDemoNotOpened`).
    public static let demoNotOpened = "Tap Look at the Demo Room again: the demo room didn't open."

    /// Where the choice to look at the demo is kept, so the next launch opens to the projects.
    public static let demoOpenedKey = "lidarGate.demoOpened"

    /// Once the demo was opened on a device without LiDAR, the app opens to the projects (round 2 of the blind review:
    /// the choice lasted only as long as the screen, so every launch asked again).
    public static func showsNeedsLiDAR(_ first: FirstScreen, demoWasOpened: Bool) -> Bool {
        first == .needsLiDAR && !demoWasOpened
    }

    /// The picture at the top of the needs-LiDAR screen: the kind of device in the person's hand.
    public static func symbol(isPhone: Bool) -> String {
        isPhone ? "iphone" : "ipad.landscape"
    }
}
