import Foundation

/// A sensor's whole log, saved in the room folder just before the app changes its interval (Aranet
/// says the change rearranges the log on the sensor). Columns of `co2-readings.csv`. It can hold
/// hours from anywhere the sensor has been, so it stays out of `co2-readings.csv` and of every
/// session: only a guided session's minutes count for the room (`CO2Session`). One file per download,
/// never written again. It goes to the lab and the export as it is (docs/EXPORT-FORMAT.md).
public enum CO2SensorLogFile {
    public static let prefix = "co2-sensor-log-before-setup-"
    public static let fileExtension = ".csv"

    /// `co2-sensor-log-before-setup-Aranet4-12345-20270115T080000Z.csv`. The sensor's name comes
    /// over the air, so only its letters and digits reach the file name.
    public static func fileName(sensorID: String, at time: Date) -> String {
        let sensor = String(sensorID.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return prefix + sensor + "-" + formatter.string(from: time) + fileExtension
    }

    public static func isLogFile(_ name: String) -> Bool {
        name.hasPrefix(prefix) && name.hasSuffix(fileExtension) && !name.contains(FileStore.temporaryMarker)
    }

    /// Writes the download as it came, atomically, and returns where.
    @discardableResult
    public static func save(_ log: [CO2Reading], sensorID: String, at time: Date, to directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(fileName(sensorID: sensorID, at: time))
        try FileStore().writeAtomically(data: Data(CO2ReadingsFile.csv(log).utf8), to: url)
        return url
    }

    /// The names of the room folder's saved logs, sorted.
    public static func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter(isLogFile).sorted()
    }
}
