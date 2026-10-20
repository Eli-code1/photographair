import Foundation

/// Which screen of a room is open, for the rule when the iPad listens for sensors.
public enum CO2SensorScreen: Equatable, Sendable {
    /// The room screen, with no camera screen over it.
    case roomScreen
    /// A camera screen (the scan, placing), with the seconds since the camera started.
    case cameraScreen(secondsSinceCameraStarted: TimeInterval)
    /// Neither.
    case none
}

/// Task 82: when the iPad listens for Aranet4 advertisements. On the room screen always, so the
/// sheet can list the sensors in range; on a camera screen only for a room with a chosen sensor,
/// and never in the camera's first 15 seconds, when the scan has the iPad to itself. Listening
/// touches nothing of the AR session (docs/AR-SESSION-RULES.md).
public enum AranetScanRules {
    public static let quietSecondsAfterCameraStart: TimeInterval = 15

    public static func scans(screen: CO2SensorScreen, sensorChosen: Bool) -> Bool {
        switch screen {
        case .roomScreen: return true
        case .cameraScreen(let seconds): return sensorChosen && seconds >= quietSecondsAfterCameraStart
        case .none: return false
        }
    }
}
