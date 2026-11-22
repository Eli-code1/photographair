import Foundation

/// Task b116: what this app may do with the iPad's location, as the person last answered iPadOS.
public enum LocationPermission: Equatable, Sendable {
    case notDetermined
    case denied
    case restricted
    case allowed
}

public enum TurnOnLocationRule {
    /// Whether the room screen shows a Turn On Location button: the room has no saved location, the person said no,
    /// and the launch takes the real location. Not asked yet: the scan asks. Restricted: the person can't change it,
    /// so a button would mislead.
    public static func offers(savedLocation: RoomLocation?, permission: LocationPermission, mode: RoomLocationMode) -> Bool {
        guard savedLocation == nil, permission == .denied else { return false }
        if case .live = mode { return true }
        return false
    }
}
