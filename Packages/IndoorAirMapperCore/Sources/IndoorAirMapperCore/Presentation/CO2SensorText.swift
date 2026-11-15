import Foundation

/// Task 82: the words of the CO2 sensors in range and of the radio's state. Task 89 moved the row
/// and its "Fetch history" to the CO2 page (`CO2SessionText`). "Sensor" is the word; nothing
/// here names the radio or its protocol, except the lines that name the switch to turn.
public enum CO2SensorText {
    public static let notSeenYet = "not seen yet"
    public static let noneInRange = "No sensor seen yet: keep the iPad within a few meters of the Aranet4 and give it a minute."
    public static let noReadingYet = "no reading yet"
    /// Build 87: under the start sheet's sensor list. The app reads only the Aranet4 (its Bluetooth
    /// announcements and its log), the one kind the owner has to test with, so it names that one.
    public static let supportedSensors = "\(AppIdentity.screenName) reads Aranet4 CO2 sensors, the kind it's tested with."
    public static let bluetoothOff = "Turn on Bluetooth to see the sensors in the room."
    public static let bluetoothRefused = "Allow Bluetooth for PhotographAir in Settings to read the sensor in the room."
    public static let bluetoothUnavailable = "This iPad can't read sensors over Bluetooth."
    public static let openSettings = "Open Settings"

    /// "612 ppm".
    public static func ppm(_ value: Int) -> String {
        "\(value) ppm"
    }

    /// "just now", "2 min ago", "3 h ago", "2 days ago".
    public static func ago(seconds: Int) -> String {
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default:
            let days = seconds / 86400
            return days == 1 ? "1 day ago" : "\(days) days ago"
        }
    }

    /// Task 89: the current reading on the CO2 page: "612 ppm, 2 min ago"; "not seen yet" before
    /// the sensor is heard; the age alone when it had no CO2.
    public static func liveValue(co2PPM: Int?, ageSeconds: Int?) -> String {
        guard let ageSeconds else { return notSeenYet }
        guard let co2PPM else { return ago(seconds: ageSeconds) }
        return "\(ppm(co2PPM)), \(ago(seconds: ageSeconds))"
    }

    /// Under the running reading's number: "Aranet4 12345, just now". The name first, so the line
    /// never starts in lower case (the voice pass of build 79).
    public static func currentLine(ageSeconds: Int?, sensorID: String) -> String {
        "\(sensorID), \(ageSeconds.map(ago(seconds:)) ?? notSeenYet)"
    }

    /// A sensor in range: "612 ppm". One that shares no readings yet gets set up when it's chosen.
    public static func inRangeValue(co2PPM: Int?, sharesReadings: Bool) -> String {
        guard sharesReadings else { return noReadingYet }
        guard let co2PPM else { return notSeenYet }
        return ppm(co2PPM)
    }
}
