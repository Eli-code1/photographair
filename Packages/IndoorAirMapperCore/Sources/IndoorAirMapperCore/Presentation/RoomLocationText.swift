import Foundation

/// Task b109: the room screen's Location row, and the one sentence iPadOS shows when it asks for the location. The
/// row shows the numbers: a town name would need Apple's lookup service over the network, which the app doesn't use.
public enum RoomLocationText {
    public static let label = "Location"

    /// "43.0731, -89.4012 (within 12 m)"; an approximate one with fewer places, since that's all it knows.
    public static func value(_ location: RoomLocation) -> String {
        if location.isApproximate {
            return "\(number(location.latitude, places: 2)), \(number(location.longitude, places: 2)) (approximate)"
        }
        return "\(number(location.latitude, places: 4)), \(number(location.longitude, places: 4)) (within \(distance(location.horizontalAccuracyMeters)))"
    }

    /// The text of `NSLocationWhenInUseUsageDescription` (project.yml for the developer copy, Config/PhotographAir.xcconfig
    /// for PhotographAir): what and why, in one sentence.
    public static func permissionText(appName: String) -> String {
        "\(appName) saves where each room is when you scan it, so the lab can link rooms to the building they're in."
    }

    public static var allTexts: [String] {
        let example = RoomLocation(latitude: 43.0731, longitude: -89.4012, horizontalAccuracyMeters: 12, isApproximate: false, takenAt: Date(timeIntervalSince1970: 0))
        var approximate = example
        approximate.isApproximate = true
        return [label, value(example), value(approximate)]
    }

    private static func number(_ value: Double, places: Int) -> String {
        String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func distance(_ meters: Double) -> String {
        if meters < 1_000 { return "\(max(1, Int(meters.rounded()))) m" }
        return "\(number(meters / 1_000, places: 1)) km"
    }
}
