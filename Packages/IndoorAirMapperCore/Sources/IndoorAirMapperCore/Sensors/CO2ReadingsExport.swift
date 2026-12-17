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
            // Task 89: a file of build 72 goes out in the columns of today, its readings marked.
            let data = try Data(contentsOf: url)
            return (fileName, Data(CO2ReadingsFile.upgraded(String(decoding: data, as: UTF8.self)).utf8))
        } catch {
            AppLog.export.error("Room \(room.id.uuidString, privacy: .public): co2-readings.csv could not be read")
            throw ExportError.roomFileUnreadable(roomName: room.name, file: fileName)
        }
    }

    /// Task 89: `co2-sessions.json` in the room folder of the export; an empty list for a room
    /// without one. A file that exists but cannot be read fails the room's export.
    static func sessionsFile(store: any ProjectStoring, room: RoomRecord, projectID: UUID) async throws -> (name: String, data: Data) {
        let name = CO2SessionsFile.fileName
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.id) else {
            return (name, try CO2SessionsFile.data([]))
        }
        do {
            // Review of task 98: the steady clock mark stays on the iPad.
            return (name, try CO2SessionsFile.dataToSend(try CO2SessionsFile.load(from: directory)))
        } catch {
            AppLog.export.error("Room \(room.id.uuidString, privacy: .public): co2-sessions.json could not be read")
            throw ExportError.roomFileUnreadable(roomName: room.name, file: name)
        }
    }

    /// Task 111: `co2-sensor-spot.json`, the sensor's spot placed on the Room Scanned screen, as the iPad keeps it, only
    /// when the room has one. A file that exists but cannot be read fails the room's export.
    static func spotFromTheScanFile(store: any ProjectStoring, room: RoomRecord, projectID: UUID) async throws -> (name: String, data: Data)? {
        let name = CO2SensorSpotFromTheScan.fileName
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.id) else { return nil }
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return (name, try Data(contentsOf: url))
        } catch {
            AppLog.export.error("Room \(room.id.uuidString, privacy: .public): \(name, privacy: .public) could not be read")
            throw ExportError.roomFileUnreadable(roomName: room.name, file: name)
        }
    }

    /// The logs saved before a sensor's setup (`CO2SensorLogFile`), byte for byte, by their own
    /// names. A file that exists but cannot be read fails the room's export.
    static func sensorLogFiles(store: any ProjectStoring, room: RoomRecord, projectID: UUID) async throws -> [(name: String, data: Data)] {
        guard let directory = await store.roomDirectoryURL(projectID: projectID, roomID: room.id) else { return [] }
        return try CO2SensorLogFile.names(in: directory).map { name in
            do {
                return (name, try Data(contentsOf: directory.appendingPathComponent(name)))
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): \(name, privacy: .public) could not be read")
                throw ExportError.roomFileUnreadable(roomName: room.name, file: name)
            }
        }
    }

    /// The README section. Starts and ends without a blank line; the README puts it between sections.
    static let readmeSection = """
        CO2 READINGS

        Every CO2 reading of a room comes from a guided session: the person starts a reading
        in the room with the sensor (an Aranet4) placed, the first 5 minutes settle, and Stop
        downloads the sensor's own log and keeps only the minutes between start and stop.
        Nothing else on the sensor enters the room.

        rooms/<room>/
          co2-readings.csv    One row per reading, in the order the iPad got them (sort by time
                              to read them in order): time, co2_ppm, temperature_c,
                              humidity_percent, pressure_hpa, sensor_id, source, session.
          co2-sessions.json   The room's sessions: id, sensorID, purpose (spot-reading for
                              now), startedAt, stoppedAt, placement (position in the room's
                              scan in meters, or none when not placed, and heightMeters),
                              notes, logReadAt, sensorIntervalSeconds, and quality: minutesRun,
                              settling, kept, flagged, and the flagged minutes by reason
                              (stuck, moved, breath, gap). A minute with two reasons counts
                              once in flagged. stoppedBySensorLimit is true when the reading
                              stopped by itself because the sensor's log was full; stoppedAt
                              is then that moment.
          co2-sensor-log-before-setup-<sensor>-<time>.csv
                              Only when the app changed a sensor's interval: the sensor's whole
                              log as it was just before, in the columns of co2-readings.csv with
                              an empty session. It can hold hours from anywhere the sensor has
                              been, so none of it counts for the room.

        When present, air.exchange.ratePerHour estimates CO2 dilution during this
        reading. It cannot identify outdoor airflow. Its quality describes the fit.
        backgroundPPM is an estimated CO2 level, adjusted for remaining occupants
        when possible. The legacy incomingAir codes describe this background only.
        outdoorLike means near the reference level, houseAir means above that band,
        and unclear means the background is unresolved. The outdoor share is unknown.
        A rise is always rough and requires the user's choice. A fall can also be rough.

        The checks of a session, per minute (starting values of the field protocol, to be
        revised): settling, the first 5 minutes; stuck, the same CO2, temperature and humidity
        for 5 readings in a row; moved, a temperature step of 2 C within 10 minutes or a
        pressure step of 1.5 hPa within 5; breath, a rise of 150 ppm within 3 minutes that
        falls back within 10; gap, a minute without a reading. A kept minute is past the
        settle, has a reading and no flag.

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
        session            The id of the session the reading was taken in (see
                           co2-sessions.json). Readings of a room file from before guided
                           sessions (build 72) say "before guided sessions": they were kept
                           as they were and count for nothing.
        A value the sensor had none for is an empty field. The same measurement can be in the
        file twice, once live and once from the log, a few seconds apart: two readings of one
        sensor within 30 seconds are one measurement, and the one from the log is the one to
        keep. A room without a sensor has the header line only.
        """
}
