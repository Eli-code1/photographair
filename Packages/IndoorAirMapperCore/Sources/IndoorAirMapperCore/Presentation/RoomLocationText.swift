import Foundation

/// Task b109: the room screen's Location row, and the one sentence iPadOS shows when it asks for the location.
/// Task 90 (the owner, 2026-11-24: "no need to show exact longitude and latitude", "genuinely no one cares about being
/// within 52m", "if offline just show nothing for location"): the row shows the street and town Apple Maps gave for the
/// saved location (`RoomPlaceName`), and there's no row without one. The exact location stays in the room's data.
public enum RoomLocationText {
    public static let label = "Location"

    /// "1234 Main St, Madison", or nil for no row: no location, or no name from Apple yet.
    public static func value(_ location: RoomLocation?) -> String? {
        RoomPlaceName.clean(location?.placeName)
    }

    /// The text of `NSLocationWhenInUseUsageDescription` (project.yml for the developer copy, Config/PhotographAir.xcconfig
    /// for PhotographAir): what and why, in one sentence.
    public static func permissionText(appName: String) -> String {
        "\(appName) saves where each room is when you scan it, so the lab can link rooms to the building they're in."
    }

    /// The value is Apple's name for the place, not a text of the app.
    public static var allTexts: [String] { [label] }
}
