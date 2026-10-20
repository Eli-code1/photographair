import Foundation

/// Task 82: the sensor chosen for a room, `co2-sensor.json` in the room folder. The sensor's
/// name is what the readings file and the lab know it by; the peripheral id is this iPad's own
/// handle for it, of no meaning elsewhere.
public struct ChosenCO2Sensor: Codable, Equatable, Sendable {
    public static let fileName = "co2-sensor.json"

    public var schemaVersion: Int
    public var sensorID: String
    public var peripheralID: String?
    public var chosenAt: Date

    public init(sensorID: String, peripheralID: String?, chosenAt: Date) {
        schemaVersion = SchemaVersion.current
        self.sensorID = sensorID
        self.peripheralID = peripheralID
        self.chosenAt = Date(timeIntervalSince1970: chosenAt.timeIntervalSince1970.rounded(.down))
    }

    /// Nil when the room has none, or the file cannot be read (then the room has none chosen).
    public static func load(from directory: URL) -> ChosenCO2Sensor? {
        let url = directory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoding.decoder().decode(ChosenCO2Sensor.self, from: data)
    }

    public func save(to directory: URL) throws {
        try FileStore().writeAtomically(data: try JSONCoding.encoder().encode(self), to: directory.appendingPathComponent(Self.fileName))
    }

    public static func remove(from directory: URL) throws {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
