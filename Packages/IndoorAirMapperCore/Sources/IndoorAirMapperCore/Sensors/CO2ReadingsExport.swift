import Foundation

/// Task 82: `co2-readings.csv` in the room folder of the export, as the iPad keeps it. A room
/// without readings gets the header alone, so every room folder has the same files. A file that
/// exists but cannot be read fails the room's export: leaving it out would lose the series without
/// a word.
enum CO2ReadingsExport {
    static let fileName = CO2ReadingsFile.fileName

    static func file(store: any ProjectStoring, room: RoomRecord, projectID: UUID) async throws -> (name: String, data: Data) {
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.id) else {
            return (fileName, Data(CO2ReadingsFile.csv([]).utf8))
        }
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return (fileName, Data(CO2ReadingsFile.csv([]).utf8)) }
        do {
            return (fileName, try Data(contentsOf: url))
        } catch {
            AppLog.export.error("Room \(room.id.uuidString, privacy: .public): co2-readings.csv could not be read")
            throw ExportError.failedToExportRoom(roomName: room.name)
        }
    }

    /// The README section. Starts and ends without a blank line; the README puts it between sections.
    static let readmeSection = """
        CO2 READINGS

        A CO2 sensor (an Aranet4) can be chosen for a room on its screen. While a screen of the
        room is open the iPad notes the sensor's current reading as the sensor announces it, and
        "Fetch history" downloads the sensor's own log, so the series covers the whole event also
        while the iPad was elsewhere.

        rooms/<room>/
          co2-readings.csv    One row per reading, in the order the iPad got them (sort by time
                              to read them in order): time, co2_ppm, temperature_c,
                              humidity_percent, pressure_hpa, sensor_id, source.

        time               ISO 8601 in UTC, whole seconds. For a reading of the sensor's log it
                           is worked out from the sensor's interval and the age of its newest
                           reading at the time of the download; for a reading seen in passing,
                           from the age the sensor announced.
        co2_ppm            Whole parts per million.
        temperature_c      Degrees Celsius, two decimals (the sensor counts twentieths).
        humidity_percent   Relative humidity, one decimal.
        pressure_hpa       Hectopascal, one decimal.
        sensor_id          The sensor's name as it announces it, for example Aranet4 12345.
        source             live: seen in passing while a screen of the room was open. history:
                           from the sensor's log.
        A value the sensor had none for is an empty field. The same measurement can be in the
        file twice, once live and once from the log, a few seconds apart: two readings of one
        sensor within 30 seconds are one measurement, and the one from the log is the one to
        keep. A room without a sensor has the header line only.
        """
}
