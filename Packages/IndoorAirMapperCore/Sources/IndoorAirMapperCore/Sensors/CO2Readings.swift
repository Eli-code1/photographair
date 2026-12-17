import Foundation

/// Where a reading came from: seen in passing in the sensor's advertisement while a screen of the
/// room was open, or downloaded from the sensor's own log.
public enum CO2ReadingSource: String, Codable, Sendable, CaseIterable {
    case live, history
}

/// Task 89: which session a reading belongs to. Only readings of a session count for the room.
/// `beforeGuidedSessions` marks the readings of a file of build 72, kept as they were.
public enum CO2ReadingSession: Hashable, Sendable, Codable {
    case none
    case beforeGuidedSessions
    case session(UUID)

    /// The text of the file's `session` column.
    public static let beforeGuidedSessionsText = "before guided sessions"

    public var id: UUID? {
        if case .session(let id) = self { return id }
        return nil
    }

    var text: String {
        switch self {
        case .none: return ""
        case .beforeGuidedSessions: return Self.beforeGuidedSessionsText
        case .session(let id): return id.uuidString
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(text: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    init(text: String) {
        if let id = UUID(uuidString: text) {
            self = .session(id)
        } else if text == Self.beforeGuidedSessionsText {
            self = .beforeGuidedSessions
        } else {
            self = .none
        }
    }
}

/// One reading of a CO2 sensor in a room. Times are whole seconds.
public struct CO2Reading: Equatable, Hashable, Sendable, Codable {
    public var time: Date
    public var co2PPM: Int?
    public var temperatureCelsius: Double?
    public var humidityPercent: Double?
    public var pressureHPa: Double?
    /// The sensor's name as it advertises it, "Aranet4 12345".
    public var sensorID: String
    public var source: CO2ReadingSource
    /// Task 89: the session the reading was taken in.
    public var session: CO2ReadingSession

    public init(time: Date, co2PPM: Int?, temperatureCelsius: Double?, humidityPercent: Double?, pressureHPa: Double?, sensorID: String, source: CO2ReadingSource, session: CO2ReadingSession = .none) {
        self.time = Date(timeIntervalSince1970: time.timeIntervalSince1970.rounded(.down))
        self.co2PPM = co2PPM
        self.temperatureCelsius = temperatureCelsius
        self.humidityPercent = humidityPercent
        self.pressureHPa = pressureHPa
        self.sensorID = sensorID
        self.source = source
        self.session = session
    }

    /// From a current reading or an advertisement: the time is `now` less the reading's age.
    public init?(_ reading: AranetReading, sensorID: String, now: Date) {
        guard let time = reading.measuredAt(now: now) else { return nil }
        self.init(time: time, co2PPM: reading.co2PPM, temperatureCelsius: reading.temperatureCelsius, humidityPercent: reading.humidityPercent, pressureHPa: reading.pressureHPa, sensorID: sensorID, source: .live)
    }

    public init(_ entry: AranetHistoryEntry, sensorID: String) {
        self.init(time: entry.time, co2PPM: entry.co2PPM, temperatureCelsius: entry.temperatureCelsius, humidityPercent: entry.humidityPercent, pressureHPa: entry.pressureHPa, sensorID: sensorID, source: .history)
    }

    /// What tells two readings apart: the sensor and the second.
    public var key: CO2ReadingKey { CO2ReadingKey(sensorID: sensorID, time: time) }
}

public struct CO2ReadingKey: Hashable, Sendable {
    public var sensorID: String
    public var time: Date
}

/// Task 82: the per room file `co2-readings.csv`. Append only: a reading, once in the file, stays;
/// a reading with the sensor and the second of one already there is not written again, except one with CO2 over one
/// without (review of task 92, M3). Rows are
/// in the order they were added, so a reader who wants time order sorts by the first column.
///
/// Columns: time (ISO 8601, UTC, whole seconds), co2_ppm (whole number), temperature_c (two
/// decimals, the sensor counts twentieths), humidity_percent (one decimal), pressure_hpa (one
/// decimal), sensor_id, source (live or history), session (task 89: the session's id; empty
/// outside any session; "before guided sessions" for a reading of a file of build 72, which had
/// seven columns and is read as such). A value the sensor had none for is an empty
/// field. RFC 4180, CRLF, UTF-8, like the other CSV files of the export.
public enum CO2ReadingsFile {
    public static let fileName = "co2-readings.csv"
    public static let header = "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source,session"
    /// The header of build 72, before guided sessions.
    public static let olderHeader = "time,co2_ppm,temperature_c,humidity_percent,pressure_hpa,sensor_id,source"
    static let lineEnding = "\r\n"
    private static let numberLocale = Locale(identifier: "en_US_POSIX")

    public static func csv(_ readings: [CO2Reading]) -> String {
        ([header] + readings.map(line)).joined(separator: lineEnding) + lineEnding
    }

    public static func line(_ reading: CO2Reading) -> String {
        [
            timeText(reading.time),
            reading.co2PPM.map(String.init) ?? "",
            number(reading.temperatureCelsius, decimals: 2),
            number(reading.humidityPercent, decimals: 1),
            number(reading.pressureHPa, decimals: 1),
            CSVExporter.escape(reading.sensorID),
            reading.source.rawValue,
            reading.session.text,
        ].joined(separator: ",")
    }

    /// The readings of a file's text. A line that does not read as a reading is skipped, so one
    /// damaged line never hides the rest. The header is recognised and skipped wherever it stands.
    public static func parse(_ text: String) -> [CO2Reading] {
        text.components(separatedBy: lineEnding).flatMap { $0.components(separatedBy: "\n") }.compactMap(reading(fromLine:))
    }

    static func reading(fromLine line: String) -> CO2Reading? {
        guard !line.isEmpty, line != header, line != olderHeader else { return nil }
        let fields = CSVFields.split(line)
        guard fields.count == 7 || fields.count == 8, let time = CSVFields.date(fields[0]), let source = CO2ReadingSource(rawValue: fields[6]), !fields[5].isEmpty else { return nil }
        // Seven columns: a line of build 72, before guided sessions.
        let session = fields.count == 8 ? CO2ReadingSession(text: fields[7]) : .beforeGuidedSessions
        return CO2Reading(
            time: time, co2PPM: co2(fields[1]), temperatureCelsius: CSVFields.double(fields[2]),
            humidityPercent: CSVFields.double(fields[3]), pressureHPa: CSVFields.double(fields[4]), sensorID: fields[5], source: source,
            session: session
        )
    }

    /// What the Aranet4 can report: 15 bits (`AranetValue.co2`).
    static let reportableCO2PPM = 0...0x7FFF

    /// A damaged file can hold any whole number; one the sensor can't report reads as none, since the chart and the
    /// breath check would overflow on it.
    static func co2(_ text: String) -> Int? {
        Int(text).flatMap { reportableCO2PPM.contains($0) ? $0 : nil }
    }

    /// Task 89: a file of build 72 in the columns of today, its readings marked "before guided
    /// sessions", in their order. A file of today comes back as it is.
    public static func upgraded(_ text: String) -> String {
        guard text.hasPrefix(olderHeader + lineEnding) || text.hasPrefix(olderHeader + "\n") || text == olderHeader else { return text }
        return csv(parse(text))
    }

    /// Task 89: writes a file of build 72 again in the columns of today (atomically), so its
    /// readings are kept and marked. True when it did; false when there is no file or it is new.
    @discardableResult
    public static func markOlderReadings(in directory: URL) throws -> Bool {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let upgraded = upgraded(text)
        guard upgraded != text else { return false }
        try FileStore().writeAtomically(data: Data(upgraded.utf8), to: url)
        return true
    }

    /// The readings of `new` that `existing` does not have, by sensor and second, in their order,
    /// without repeats among themselves. This is what an append writes.
    /// Review of task 92, M3: a row without CO2 doesn't keep out a row with CO2 of the same sensor and second (a
    /// download that came back short in build 96, then a whole one); `CO2ReadingsJoin.joined` keeps the one with CO2.
    public static func additions(to existing: [CO2Reading], adding new: [CO2Reading]) -> [CO2Reading] {
        var seen = Set(existing.map(\.key))
        var seenWithCO2 = Set(existing.filter { $0.co2PPM != nil }.map(\.key))
        var result: [CO2Reading] = []
        for reading in new {
            let held = reading.co2PPM == nil ? seen.contains(reading.key) : seenWithCO2.contains(reading.key)
            guard !held else { continue }
            seen.insert(reading.key)
            if reading.co2PPM != nil { seenWithCO2.insert(reading.key) }
            result.append(reading)
        }
        return result
    }

    /// The readings of the room folder's file; none when the room has no file. A file that exists
    /// but cannot be read is an error, so nothing is written over it.
    public static func load(from directory: URL) throws -> [CO2Reading] {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// Appends the new readings (deduplicated against the file) and returns how many were added.
    /// The whole file is written again atomically: it is small, and a half written file would
    /// lose everything after the cut.
    @discardableResult
    public static func append(_ new: [CO2Reading], to directory: URL) throws -> Int {
        try appending(new, to: directory).added
    }

    /// Audit CO2UI-6: `append` that also hands back every reading the file now holds, so the caller doesn't read
    /// the file again.
    public static func appending(_ new: [CO2Reading], to directory: URL) throws -> (added: Int, all: [CO2Reading]) {
        let url = directory.appendingPathComponent(fileName)
        let exists = FileManager.default.fileExists(atPath: url.path)
        let text = exists ? String(decoding: try Data(contentsOf: url), as: UTF8.self) : ""
        let existing = parse(text)
        let added = additions(to: existing, adding: new)
        guard !added.isEmpty || !exists else { return (0, existing) }
        // Audit SENS-7: the file's own text with the new lines after it, so a row this build can't read stays as it was.
        let written = exists && !text.isEmpty
            ? text + (text.hasSuffix(lineEnding) || text.hasSuffix("\n") ? "" : lineEnding) + added.map(line).map { $0 + lineEnding }.joined()
            : csv(added)
        try FileStore().writeAtomically(data: Data(written.utf8), to: url)
        return (added.count, existing + added)
    }

    /// Audit CO2UI-6: one formatter for every line (one per line cost thousands a minute). ISO8601DateFormatter is
    /// safe to share between threads.
    nonisolated(unsafe) private static let timeFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    static func timeText(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    private static func number(_ value: Double?, decimals: Int) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(decimals)f", locale: numberLocale, value)
    }
}

/// The fields of one CSV line (RFC 4180: quotes around a field with a comma, quotes doubled).
enum CSVFields {
    static func split(_ line: String) -> [String] {
        var fields: [String] = []
        var field = ""
        var quoted = false
        var previousQuote = false
        for character in line {
            if quoted {
                if character == "\"" {
                    if previousQuote {
                        field.append("\"")
                        previousQuote = false
                    } else {
                        previousQuote = true
                    }
                } else if previousQuote {
                    quoted = false
                    previousQuote = false
                    if character == "," {
                        fields.append(field)
                        field = ""
                    } else {
                        field.append(character)
                    }
                } else {
                    field.append(character)
                }
            } else if character == "\"", field.isEmpty {
                quoted = true
            } else if character == "," {
                fields.append(field)
                field = ""
            } else {
                field.append(character)
            }
        }
        fields.append(field)
        return fields
    }

    /// Audit CO2UI-6: shared, as `CO2ReadingsFile.timeText`'s.
    nonisolated(unsafe) private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ text: String) -> Date? {
        dateFormatter.date(from: text)
    }

    /// "nan" and "inf" read as numbers in Swift, but no JSON can hold them, so a damaged file with one
    /// would stop the readings' rows. The app writes such a value as empty, so it reads as none.
    static func double(_ text: String) -> Double? {
        guard !text.isEmpty, let value = Double(text), value.isFinite else { return nil }
        return value
    }
}

/// How the sensor's log and the readings seen in passing become one series. A reading seen in
/// passing is the newest reading of the sensor at that moment, timed from its age; the log holds
/// the same reading at the sensor's own spacing. Two readings of one sensor within 30 seconds are
/// the same measurement, and the log's one wins.
public enum CO2ReadingsJoin {
    public static let sameMeasurementSeconds: TimeInterval = 30

    /// The series, oldest first: every reading of the log, and the readings seen in passing that
    /// no reading of the log is within 30 seconds of. Audit H5: a reading of the log without CO2
    /// gives way to the same reading of a later download with its CO2.
    public static func joined(_ readings: [CO2Reading]) -> [CO2Reading] {
        let sorted = readings.sorted { $0.time < $1.time }
        let allHistory = sorted.filter { $0.source == .history }
        // Review of task 92, L7: the log's times with CO2, per sensor, sorted, so each reading is looked up, not compared
        // with all the others (a build 96 file can hold thousands of rows without CO2).
        var withCO2: [String: [TimeInterval]] = [:]
        for reading in allHistory where reading.co2PPM != nil {
            withCO2[reading.sensorID, default: []].append(reading.time.timeIntervalSince1970)
        }
        func hasCO2Reading(near reading: CO2Reading) -> Bool {
            guard let times = withCO2[reading.sensorID] else { return false }
            return hasTime(near: reading.time.timeIntervalSince1970, in: times)
        }
        let history = allHistory.filter { $0.co2PPM != nil || !hasCO2Reading(near: $0) }
        let live = sorted.filter { $0.source == .live }
        // Review of task 92, L6: only a log reading with CO2 hides the same measurement seen in passing.
        let kept = live.filter { !hasCO2Reading(near: $0) }
        return (history + kept).sorted { $0.time < $1.time }
    }

    /// A reading seen in passing is a new measurement when the last one noted was 30 seconds or
    /// more before it (the sensor advertises the same reading many times).
    public static func isNewMeasurement(lastTime: Date?, time: Date) -> Bool {
        guard let lastTime else { return true }
        return time.timeIntervalSince(lastTime) >= sameMeasurementSeconds
    }
}

/// What the room screen says: how many readings the room has, and the span they cover.
public struct CO2ReadingsSummary: Equatable, Sendable {
    public var count: Int
    public var first: Date?
    public var last: Date?

    public init(_ readings: [CO2Reading]) {
        let series = CO2ReadingsJoin.joined(readings)
        count = series.count
        first = series.first?.time
        last = series.last?.time
    }
}
