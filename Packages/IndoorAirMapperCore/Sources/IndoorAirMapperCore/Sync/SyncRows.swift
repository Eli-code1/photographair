import Foundation

/// The lists of the lab's folder, by their exact names on the server.
public enum SyncList: String, Sendable, CaseIterable {
    case pictures = "Pictures"
    case roomVersions = "RoomVersions"
    case ventVersions = "VentVersions"
    case samplerVersions = "SamplerVersions"
    case projectVersions = "ProjectVersions"
    case uploads = "Uploads"
    case devices = "Devices"
    /// Task 82: one row per CO2 reading of a room.
    case co2Readings = "CO2Readings"
    /// Task 87: one row per log file of the app sent to the lab.
    case appLogs = "AppLogs"
}

/// One cell of a row, as JSON writes it.
public enum SyncRowValue: Equatable, Sendable, Encodable {
    case text(String), number(Double), integer(Int), bool(Bool)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let text): try container.encode(text)
        case .number(let number): try container.encode(number)
        case .integer(let integer): try container.encode(integer)
        case .bool(let bool): try container.encode(bool)
        }
    }
}

public typealias SyncRow = [String: SyncRowValue]

/// Task 81: the row dictionaries for each list, from the room's files. Every row carries `sentAt`,
/// because the lists are append only and the lab's queries show the newest version of each thing.
/// Dates are ISO 8601 text in UTC, whole seconds; positions are meters in the frame of the scan.
public enum SyncRows {
    public static let schemaName = "lists"

    /// Nil for a file that gets no row (sidecars, room files, the map, the model).
    public static func pictureRow(_ file: SyncFile, deviceID: String, projectID: UUID, roomID: UUID, batchID: UUID) -> SyncRow? {
        guard let kind = file.kind.pictureKind else { return nil }
        var row: SyncRow = [
            "sha256": .text(file.sha256), "roomID": .text(roomID.uuidString), "projectID": .text(projectID.uuidString),
            "deviceID": .text(deviceID), "batchID": .text(batchID.uuidString), "kind": .text(kind),
            "filePath": .text(file.labKeyPath), "bytes": .integer(Int(file.bytes)),
        ]
        if let facts = file.picture {
            row["takenAt"] = .text(dateText(facts.takenAt))
            if let pose = facts.pose, pose.count == 16 { row["pose"] = .text(pose.map(numberText).joined(separator: ",")) }
            if let answer = facts.answer { row["answer"] = .text(answer) }
        }
        return row
    }

    /// The same row from the record's entry, for a picture whose row waits since an earlier run.
    public static func pictureRow(_ entry: SendRecordEntry, deviceID: String, projectID: UUID, roomID: UUID, batchID: UUID) -> SyncRow {
        let file = SyncFile(kind: entry.kind, localURL: URL(fileURLWithPath: "/"), relativePath: "", sha256: entry.sha256, bytes: entry.bytes, labKeyPath: entry.labKeyPath, picture: entry.picture)
        return pictureRow(file, deviceID: deviceID, projectID: projectID, roomID: roomID, batchID: batchID) ?? [:]
    }

    /// Task 88: `folder` (and `roomFolder`, the same, should the lab take a column named folder for
    /// its own) is the room's folder in the lab, `devices/<device>/projects/<project>/rooms/<room>`.
    public static func roomVersionRow(room: RoomRecord, samplerCount: Int, ventCount: Int, deviceID: String, sentAt: Date) -> SyncRow {
        let folder = SyncManifest.roomFolder(deviceID: deviceID, projectID: room.projectID, roomID: room.id)
        var row: SyncRow = [
            "roomID": .text(room.id.uuidString), "projectID": .text(room.projectID.uuidString), "name": .text(room.name),
            "scanStatus": .text(room.scanStatus.rawValue), "samplerCount": .integer(samplerCount), "ventCount": .integer(ventCount),
            "folder": .text(folder), "roomFolder": .text(folder), "sentAt": .text(dateText(sentAt)),
        ]
        if let scannedAt = room.scanCompletedAt { row["scannedAt"] = .text(dateText(scannedAt)) }
        // Task b109: the room's location. A list without these columns ignores them; room.json carries them too.
        if let location = room.location {
            row["latitude"] = .number(location.latitude)
            row["longitude"] = .number(location.longitude)
            row["locationAccuracyMeters"] = .number(location.horizontalAccuracyMeters)
            row["locationApproximate"] = .bool(location.isApproximate)
            row["locationTakenAt"] = .text(dateText(location.takenAt))
        }
        return row
    }

    public static func ventRows(_ annotations: RoomAnnotations, sentAt: Date) -> [SyncRow] {
        annotations.hvac.map { vent in
            let position = vent.transform.position
            var row: SyncRow = [
                "ventID": .text(vent.id.uuidString), "roomID": .text(annotations.roomID.uuidString), "type": .text(vent.type.rawValue),
                "x": .number(Double(position.x)), "y": .number(Double(position.y)), "z": .number(Double(position.z)),
                "source": .text(vent.detectionMethod.rawValue), "markedDuringScan": .bool(vent.provenance.markedDuringScan ?? false),
                "sentAt": .text(dateText(sentAt)),
            ]
            if let width = vent.widthMeters { row["widthMeters"] = .number(width) }
            if let height = vent.heightMeters { row["heightMeters"] = .number(height) }
            // Task b111, fix round 1: the tilt the scan measured, in whole degrees.
            if let tilt = vent.plateTiltDegrees { row["plateTiltDegrees"] = .integer(tilt) }
            return row
        }
    }

    public static func samplerRows(_ annotations: RoomAnnotations, sentAt: Date) -> [SyncRow] {
        annotations.samplers.map { sampler in
            let position = sampler.transform.position
            var row: SyncRow = [
                "samplerID": .text(sampler.id.uuidString), "roomID": .text(annotations.roomID.uuidString), "label": .text(sampler.samplerID),
                "x": .number(Double(position.x)), "y": .number(Double(position.y)), "z": .number(Double(position.z)),
                "sentAt": .text(dateText(sentAt)),
            ]
            if let type = sampler.samplerType { row["type"] = .text(type) }
            return row
        }
    }

    public static func projectVersionRow(_ project: Project, sentAt: Date) -> SyncRow {
        var row: SyncRow = [
            "projectID": .text(project.id.uuidString), "name": .text(project.name), "date": .text(dateText(project.date)),
            "sentAt": .text(dateText(sentAt)),
        ]
        if let site = project.site { row["site"] = .text(site) }
        if let investigator = project.investigator { row["investigator"] = .text(investigator) }
        if let notes = project.notes { row["notes"] = .text(notes) }
        return row
    }

    /// Task 82: one row per reading of co2-readings.csv. A value the sensor had none for is left out.
    /// Task 89: only the readings of a session are rows (readings outside a session never count
    /// for the room), and each row carries the session's id in `session`.
    public static func co2ReadingRows(_ readings: [CO2Reading], roomID: UUID, sentAt: Date) -> [SyncRow] {
        readings.compactMap { reading in
            guard let sessionID = reading.session.id else { return nil }
            var row: SyncRow = [
                "roomID": .text(roomID.uuidString), "sensorID": .text(reading.sensorID), "time": .text(dateText(reading.time)),
                "source": .text(reading.source.rawValue), "sentAt": .text(dateText(sentAt)), "session": .text(sessionID.uuidString),
            ]
            if let co2 = reading.co2PPM { row["co2"] = .integer(co2) }
            if let temperature = reading.temperatureCelsius { row["temperature"] = .number(temperature) }
            if let humidity = reading.humidityPercent { row["humidity"] = .number(humidity) }
            if let pressure = reading.pressureHPa { row["pressure"] = .number(pressure) }
            return row
        }
    }

    public static func uploadRow(batchID: UUID, deviceID: String, startedAt: Date, finishedAt: Date, files: Int, bytes: Int64, outcome: String) -> SyncRow {
        [
            "batchID": .text(batchID.uuidString), "deviceID": .text(deviceID), "startedAt": .text(dateText(startedAt)),
            "finishedAt": .text(dateText(finishedAt)), "files": .integer(files), "bytes": .integer(Int(bytes)), "outcome": .text(outcome),
        ]
    }

    /// Task 87: one row per log file (or piece of the live one) sent. `bytes` is how much of the
    /// file the lab holds after this send; `warnings` counts its lines with WARNING, error or failed.
    public static func appLogRow(deviceID: String, file: String, filePath: String, startedAt: Date, bytes: Int64, warnings: Int, appBuild: String, sentAt: Date) -> SyncRow {
        [
            "deviceID": .text(deviceID), "file": .text(file), "filePath": .text(filePath), "startedAt": .text(dateText(startedAt)),
            "bytes": .integer(Int(bytes)), "warnings": .integer(warnings), "appBuild": .text(appBuild), "sentAt": .text(dateText(sentAt)),
        ]
    }

    /// Task 94 (code audit SYNC-14): the Devices row goes again when the iPad's ID differs from the one it was sent for
    /// (a backup restored onto another iPad brings the old settings along). A build that kept only a date sends once more;
    /// the lab's key answers a second row for the same ID as already there.
    public static func devicesRowDue(sentFor: String?, deviceID: String) -> Bool {
        sentFor != deviceID
    }

    public static func deviceRow(deviceID: String, name: String, model: String, appBuild: String, enrolledOn: Date) -> SyncRow {
        ["deviceID": .text(deviceID), "name": .text(name), "model": .text(model), "appBuild": .text(appBuild), "enrolledOn": .text(dateText(enrolledOn))]
    }

    /// The body of `insertRows.api`: `{"schemaName":"lists","queryName":"Pictures","rows":[...]}`.
    /// The key column of a list keyed by one of its own columns, nil for the append-only lists.
    public static func keyColumn(of list: SyncList) -> String? {
        switch list {
        case .pictures: return "sha256"
        case .devices: return "deviceID"
        case .uploads: return "batchID"
        // Review 1 of task 139, M1: one row per piece the lab holds, so its lab path is the row's key. Once the lab's
        // list is keyed on it, a row whose answer was lost and goes again answers as there (docs/SYNC.md).
        case .appLogs: return "filePath"
        default: return nil
        }
    }

    /// The rows with the first of each key only, in their order (lists without a key column: all rows).
    public static func uniqueByKey(_ rows: [SyncRow], list: SyncList) -> [SyncRow] {
        guard let column = keyColumn(of: list) else { return rows }
        var seen = Set<String>()
        return rows.filter { row in
            guard case .text(let key)? = row[column] else { return true }
            return seen.insert(key).inserted
        }
    }

    public static func insertBody(list: SyncList, rows: [SyncRow]) throws -> Data {
        try JSONCoding.encoder().encode(InsertBody(schemaName: schemaName, queryName: list.rawValue, rows: rows))
    }

    private struct InsertBody: Encodable {
        var schemaName: String
        var queryName: String
        var rows: [SyncRow]
    }

    static func dateText(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    /// "1", "0.5", "-3": the shortest text that reads back as the same number.
    private static func numberText(_ value: Float) -> String {
        value == value.rounded() && abs(value) < 1e9 ? String(Int(value)) : String(value)
    }
}
