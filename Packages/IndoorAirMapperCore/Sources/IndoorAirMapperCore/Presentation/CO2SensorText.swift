import Foundation

/// Task 82: the words of the CO2 sensor row on the room screen and of its sheet. "Sensor" is
/// the word; nothing here names the radio or its protocol.
public enum CO2SensorText {
    public static let rowTitle = "CO2 sensor"
    public static let noneChosen = "None chosen"
    public static let notSeenYet = "not seen yet"
    public static let fetchHistory = "Fetch history"
    public static let fetching = "Reading the sensor's log"
    public static let sheetTitle = "Sensors in range"
    public static let noneRow = "None"
    public static let noneInRange = "No sensor seen yet: keep the iPad within a few meters of the Aranet4 and give it a minute."
    public static let noReadingsShared = "No readings shared: turn on Smart Home integration in the Aranet app."
    public static let bluetoothOff = "Turn on Bluetooth to see the sensors in the room."
    public static let bluetoothRefused = "Allow Bluetooth for PhotographAir in Settings to read the sensor in the room."
    public static let bluetoothUnavailable = "This iPad can't read sensors over Bluetooth."
    public static let openSettings = "Open Settings"
    public static let logNotRead = "The sensor's log couldn't be read this time: stay within a few meters of it and try again."
    public static let noReadingsYet = "No readings yet"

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

    /// The value of the row for a chosen sensor: "Aranet4 12345, 612 ppm, 2 min ago"; without a
    /// reading yet "Aranet4 12345, not seen yet"; with a reading the sensor had no CO2 for, the
    /// age alone.
    public static func chosenValue(name: String, co2PPM: Int?, ageSeconds: Int?) -> String {
        guard let ageSeconds else { return "\(name), \(notSeenYet)" }
        guard let co2PPM else { return "\(name), \(ago(seconds: ageSeconds))" }
        return "\(name), \(ppm(co2PPM)), \(ago(seconds: ageSeconds))"
    }

    /// A row of the sheet: "612 ppm", or what to do when the sensor shares no readings.
    public static func inRangeValue(co2PPM: Int?, sharesReadings: Bool) -> String {
        guard sharesReadings else { return noReadingsShared }
        guard let co2PPM else { return notSeenYet }
        return ppm(co2PPM)
    }

    /// "612 readings since Oct 19, 9:14 AM"; `sinceText` is the first time as the screen formats it.
    public static func historyValue(count: Int, sinceText: String?) -> String {
        guard count > 0, let sinceText else { return noReadingsYet }
        return count == 1 ? "1 reading since \(sinceText)" : "\(count) readings since \(sinceText)"
    }
}
