import Foundation

/// Task 89: every CO2 reading of a room comes from a guided session (the design note
/// docs/superpowers/specs/2026-10-27-co2-placement-check.md, "Every CO2 reading comes from a
/// guided session"). A session belongs to a room and a sensor; the person starts it in the room
/// with the sensor placed, the first minutes settle, and the stop keeps only the minutes of the
/// session that passed the checks. Nothing else on the sensor (the backpack hours) enters the room.

/// What a session is for. Only the spot reading is offered now; the others are the next steps
/// of the field protocol (colocation of several sensors, the routine screen, the decay test).
public enum CO2SessionPurpose: String, Codable, Sendable, CaseIterable {
    case spotReading = "spot-reading"
    case colocation
    case screen
    case decay

    public static let offered: [CO2SessionPurpose] = [.spotReading]
}

/// Where the sensor sits: a position in the room from the camera (in the room's scan, metres),
/// or not placed, and its height above the floor in metres when the person gave it.
public struct CO2SensorPlacement: Codable, Equatable, Hashable, Sendable {
    public var position: CodableVector3?
    public var heightMeters: Double?
    /// Task 118 (the flow audit's M2): how the frame was lined up when the camera placed the sensor
    /// (`FrameAlignmentRecord`). Nil without a position, for a place from the scan's own session, and in files written
    /// before it existed.
    public var frameAlignment: FrameAlignmentRecord?

    /// Review of task 99: a position or height that isn't a number (NaN, infinite, from the camera) is left out here,
    /// where the placement is made, so it reads "not placed" and the sessions file can always be saved.
    public init(position: CodableVector3?, heightMeters: Double?, frameAlignment: FrameAlignmentRecord? = nil) {
        self.position = position.flatMap { [$0.x, $0.y, $0.z].allSatisfy(\.isFinite) ? $0 : nil }
        self.heightMeters = heightMeters.flatMap { $0.isFinite ? $0 : nil }
        self.frameAlignment = self.position == nil ? nil : frameAlignment
    }

    public static func notPlaced(heightMeters: Double?) -> CO2SensorPlacement {
        CO2SensorPlacement(position: nil, heightMeters: heightMeters)
    }

    public var isPlaced: Bool { position != nil }
}

public struct CO2Session: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var roomID: UUID
    /// The sensor's name, "Aranet4 12345", as in co2-readings.csv.
    public var sensorID: String
    public var purpose: CO2SessionPurpose
    public var startedAt: Date
    public var stoppedAt: Date?
    public var placement: CO2SensorPlacement
    public var notes: String
    /// When the sensor's log was downloaded after the stop; nil until it was.
    public var logReadAt: Date?
    /// The sensor's oldest reading when the log was read, only when this reading's earliest minutes had
    /// already gone by then. With no `logReadAt`, every minute had gone.
    public var logAgedOffBefore: Date?
    /// Worked out at the stop (and again when the log comes in).
    public var quality: CO2SessionQuality?
    /// The sensor's logging interval at the start, in seconds, when the iPad knew it.
    public var sensorIntervalSeconds: Int?
    /// Who was in the room and what the fit found; nil until the person says who was there.
    public var air: CO2SessionAir?
    /// Build 84: true when the reading stopped by itself at its last safe date (`CO2SensorLimitStop`), when the
    /// sensor's log was full. Absent for a reading the person stopped, and in older files.
    public var stoppedBySensorLimit: Bool?
    /// Audit SENS-8: the iPad's steady clock at the start (`CO2ClockMark`); absent in older files and when the system
    /// didn't say.
    public var startClock: CO2ClockMark?
    /// Audit SENS-8: how far the iPad's clock was moved while the reading's minutes came in, in seconds (negative: set
    /// back), when more than a minute. Absent when no move was seen.
    public var clockMovedSeconds: Double?

    public init(id: UUID = UUID(), roomID: UUID, sensorID: String, purpose: CO2SessionPurpose, startedAt: Date, placement: CO2SensorPlacement, notes: String, sensorIntervalSeconds: Int? = nil) {
        self.id = id
        self.roomID = roomID
        self.sensorID = sensorID
        self.purpose = purpose
        self.startedAt = Date(timeIntervalSince1970: startedAt.timeIntervalSince1970.rounded(.down))
        self.placement = placement
        self.notes = notes
        self.sensorIntervalSeconds = sensorIntervalSeconds
    }

    public var isRunning: Bool { stoppedAt == nil }
}

/// What a minute of a session can be flagged for. Settling is the start; the others are checks.
public enum CO2MinuteFlag: String, Codable, Sendable, CaseIterable {
    /// The first minutes after placement (`CO2SessionRules.settleMinutes`).
    case settling
    /// The same CO2, temperature and humidity for several readings in a row: the sensor is not
    /// logging properly (the protocol's repeated value lesson).
    case stuck
    /// A step in temperature or pressure: the sensor was moved, or is in a bag.
    case moved
    /// A sharp rise that falls back: someone breathed on the sensor.
    case breath
    /// No reading in the minute.
    case gap
}

/// One minute of a session: minute `index` starts `index` minutes after the start.
public struct CO2SessionMinute: Equatable, Sendable {
    public var index: Int
    public var start: Date
    public var reading: CO2Reading?
    public var flags: Set<CO2MinuteFlag>

    /// A kept minute counts for the room: it has a reading, it is past the settle, no check flagged it.
    public var isKept: Bool { reading != nil && flags.isEmpty }
}

/// The rules of a session. The thresholds are starting values from the field protocol
/// ("CO2-Informed Air Sampler Placement: Field Protocol", 2026-10-23, as the design note maps it),
/// to be revised after the validation rooms; never tuned to the owner's rooms.
extension CO2Session {
    /// The readings of a log between the start and the stop, marked as this session's. A session
    /// that hasn't stopped takes none.
    public func readings(fromLog log: [CO2Reading]) -> [CO2Reading] {
        guard let stoppedAt else { return [] }
        return log.filter { $0.time >= startedAt && $0.time < stoppedAt }.map { reading in
            var tagged = reading
            tagged.session = .session(id)
            return tagged
        }
    }
}

public enum CO2SessionRules {
    /// Minutes dropped after the start while the sensor settles where it was put.
    public static let settleMinutes = 5
    /// The logging interval the protocol needs.
    public static let expectedIntervalSeconds = 60

    /// Stuck: this many readings in a row with the same CO2, temperature and humidity.
    public static let stuckReadingsInARow = 5

    /// Moved: a temperature step of this many degrees C or more within this many minutes.
    public static let movedTemperatureStepCelsius = 2.0
    public static let movedTemperatureWithinMinutes = 10
    /// Moved: a pressure step of this many hPa or more within this many minutes (weather moves
    /// the pressure more slowly than this; a flight of stairs does it in a minute).
    public static let movedPressureStepHPa = 1.5
    public static let movedPressureWithinMinutes = 5

    /// Breath: a rise of this many ppm or more over this many minutes or less...
    public static let breathRisePPM = 150
    public static let breathRiseWithinMinutes = 3
    /// ...that falls back within this many minutes to this many ppm above where it rose from.
    public static let breathFallsBackWithinMinutes = 10
    public static let breathFallsBackToPPM = 50

    /// The readings of the session: its sensor's, between start and stop, the log winning over
    /// the same reading seen in passing (`CO2ReadingsJoin`), oldest first.
    public static func sessionReadings(start: Date, stop: Date, sensorID: String, readings: [CO2Reading]) -> [CO2Reading] {
        CO2ReadingsJoin.joined(readings.filter { $0.sensorID == sensorID && $0.time >= start && $0.time < stop })
    }

    /// The most minutes a reading has: 60 days, more than the sensor's log holds at its longest interval (5,040
    /// readings 10 minutes apart, 35 days). A damaged sessions file can hold any start and stop, and a minute for
    /// every minute since the year 1 would run the iPad out of memory.
    public static let longestMinutes = 60 * 24 * 60

    /// The whole minutes from start to stop with their reading (the first of the minute, the log's
    /// before one seen in passing) and flags, at most `longestMinutes`.
    public static func minutes(start: Date, stop: Date, sensorID: String, readings: [CO2Reading]) -> [CO2SessionMinute] {
        let count = Int(min(max(0, (stop.timeIntervalSince(start) / 60).rounded(.down)), Double(longestMinutes)))
        let end = start.addingTimeInterval(Double(count * 60))
        var minutes = (0..<count).map { CO2SessionMinute(index: $0, start: start.addingTimeInterval(Double($0 * 60)), reading: nil, flags: []) }
        for reading in sessionReadings(start: start, stop: end, sensorID: sensorID, readings: readings) {
            let index = Int((reading.time.timeIntervalSince(start) / 60).rounded(.down))
            guard minutes.indices.contains(index) else { continue }
            // The first of the minute, a reading of the log before one seen in passing.
            // Review of task 92, L6: a reading with CO2 before one without.
            if let kept = minutes[index].reading {
                let betterCO2 = kept.co2PPM == nil && reading.co2PPM != nil
                let logOverPassing = kept.source == .live && reading.source == .history && (reading.co2PPM != nil || kept.co2PPM == nil)
                guard betterCO2 || logOverPassing else { continue }
            }
            minutes[index].reading = reading
        }
        for index in minutes.indices {
            if index < settleMinutes { minutes[index].flags.insert(.settling) }
            if minutes[index].reading == nil { minutes[index].flags.insert(.gap) }
        }
        for index in stuckMinutes(minutes) { minutes[index].flags.insert(.stuck) }
        for index in movedMinutes(minutes) { minutes[index].flags.insert(.moved) }
        for index in breathMinutes(minutes) { minutes[index].flags.insert(.breath) }
        return minutes
    }

    // MARK: Stuck

    static func stuckMinutes(_ minutes: [CO2SessionMinute]) -> Set<Int> {
        var result = Set<Int>()
        var run: [Int] = []
        func close() {
            if run.count >= stuckReadingsInARow { result.formUnion(run) }
            run = []
        }
        for minute in minutes {
            guard let reading = minute.reading, reading.co2PPM != nil else {
                close()
                continue
            }
            if let last = run.last, let previous = minutes[last].reading, !sameValues(previous, reading) { close() }
            run.append(minute.index)
        }
        close()
        return result
    }

    private static func sameValues(_ a: CO2Reading, _ b: CO2Reading) -> Bool {
        a.co2PPM == b.co2PPM && a.temperatureCelsius == b.temperatureCelsius && a.humidityPercent == b.humidityPercent
    }

    // MARK: Moved

    static func movedMinutes(_ minutes: [CO2SessionMinute]) -> Set<Int> {
        steps(minutes, value: \.temperatureCelsius, step: movedTemperatureStepCelsius, withinMinutes: movedTemperatureWithinMinutes)
            .union(steps(minutes, value: \.pressureHPa, step: movedPressureStepHPa, withinMinutes: movedPressureWithinMinutes))
    }

    /// The minutes of every step: the shortest stretches (from a reading to a later one within
    /// the window) over which the value changed by `step` or more, no shorter stretch inside them
    /// doing the same. Stretches that lie within the window of each other are one stretch (the
    /// sensor went into the bag and came out again: the minutes between are not where it was put).
    static func steps(_ minutes: [CO2SessionMinute], value: KeyPath<CO2Reading, Double?>, step: Double, withinMinutes window: Int) -> Set<Int> {
        let points = minutes.compactMap { minute in minute.reading?[keyPath: value].map { (minute.index, $0) } }
        var stretches: [(Int, Int)] = []
        for (j, later) in points.enumerated() {
            // The latest earlier reading within the window that differs by the step.
            var k = j - 1
            while k >= 0, later.0 - points[k].0 <= window {
                if abs(later.1 - points[k].1) >= step - 1e-9 {
                    stretches.append((points[k].0, later.0))
                    break
                }
                k -= 1
            }
        }
        let shortest = stretches.filter { outer in
            !stretches.contains { inner in inner != outer && inner.0 >= outer.0 && inner.1 <= outer.1 }
        }.sorted { $0.0 < $1.0 }
        var merged: [(Int, Int)] = []
        for stretch in shortest {
            if let last = merged.last, stretch.0 - last.1 <= window {
                merged[merged.count - 1].1 = max(last.1, stretch.1)
            } else {
                merged.append(stretch)
            }
        }
        return Set(merged.flatMap { Array($0.0...$0.1) })
    }

    // MARK: Breath

    /// The minutes from the first of a sharp rise up to the last before the CO2 fell back. A rise
    /// is the shortest stretch of `breathRiseWithinMinutes` or less over which the CO2 went up by
    /// `breathRisePPM` or more; it is breath only when the CO2 falls back to within
    /// `breathFallsBackToPPM` of where it rose from in `breathFallsBackWithinMinutes` after the top.
    /// A rise that stays is the room.
    static func breathMinutes(_ minutes: [CO2SessionMinute]) -> Set<Int> {
        let points = minutes.compactMap { minute in minute.reading?.co2PPM.map { (minute.index, $0) } }
        var rises: [(base: Int, top: Int, baseValue: Int)] = []
        for (j, top) in points.enumerated() {
            var k = j - 1
            while k >= 0, top.0 - points[k].0 <= breathRiseWithinMinutes {
                if top.1 - points[k].1 >= breathRisePPM {
                    rises.append((points[k].0, top.0, points[k].1))
                    break
                }
                k -= 1
            }
        }
        let shortest = rises.filter { outer in
            !rises.contains { inner in (inner.base, inner.top) != (outer.base, outer.top) && inner.base >= outer.base && inner.top <= outer.top }
        }
        var result = Set<Int>()
        for rise in shortest {
            guard let back = points.first(where: { $0.0 > rise.top && $0.0 - rise.top <= breathFallsBackWithinMinutes && $0.1 <= rise.baseValue + breathFallsBackToPPM }) else { continue }
            result.formUnion((rise.base + 1)..<back.0)
        }
        return result
    }
}

/// The session's quality: minutes run, kept, flagged and why. A minute flagged for two reasons
/// counts once in `flagged` and once under each reason. Settling minutes are neither kept nor
/// flagged, and the checks are counted only after the settle.
public struct CO2SessionQuality: Codable, Equatable, Hashable, Sendable {
    public var minutesRun: Int
    public var settling: Int
    public var kept: Int
    public var flagged: Int
    public var stuck: Int
    public var moved: Int
    public var breath: Int
    public var gap: Int

    public init(minutesRun: Int, settling: Int, kept: Int, flagged: Int, stuck: Int, moved: Int, breath: Int, gap: Int) {
        self.minutesRun = minutesRun
        self.settling = settling
        self.kept = kept
        self.flagged = flagged
        self.stuck = stuck
        self.moved = moved
        self.breath = breath
        self.gap = gap
    }

    public init(_ minutes: [CO2SessionMinute]) {
        let checked = minutes.filter { !$0.flags.contains(.settling) }
        self.init(
            minutesRun: minutes.count,
            settling: minutes.count - checked.count,
            kept: checked.filter(\.isKept).count,
            flagged: checked.filter { !$0.isKept }.count,
            stuck: checked.filter { $0.flags.contains(.stuck) }.count,
            moved: checked.filter { $0.flags.contains(.moved) }.count,
            breath: checked.filter { $0.flags.contains(.breath) }.count,
            gap: checked.filter { $0.flags.contains(.gap) }.count
        )
    }
}

/// The file `co2-sessions.json` of a room folder.
public struct CO2SessionsDocument: Codable, Equatable, Sendable, SchemaVersionedDocument {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var sessions: [CO2Session]

    public init(sessions: [CO2Session]) {
        schemaVersion = Self.currentSchemaVersion
        self.sessions = sessions
    }
}

public enum CO2SessionsFile {
    public static let fileName = "co2-sessions.json"

    /// The room's sessions, oldest first; none without a file. A file that exists but cannot be
    /// read is an error, so nothing is written over it.
    public static func load(from directory: URL) throws -> [CO2Session] {
        let url = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let document = try SchemaMigration.decode(CO2SessionsDocument.self, from: Data(contentsOf: url), file: fileName)
        return document.sessions.sorted { $0.startedAt < $1.startedAt }
    }

    public enum LoadFailure: Equatable, Sendable {
        /// The file's contents can't be understood: it won't get better, so it moves aside.
        case damaged
        /// The iPad couldn't open it just now: it stays where it is, and nothing is written over it.
        case notOpenedJustNow
    }

    public static func failure(of error: Error) -> LoadFailure {
        if case .corruptFile = error as? PersistenceError { return .damaged }
        return error is DecodingError ? .damaged : .notOpenedJustNow
    }

    /// The file that couldn't be read moves aside under a dated name before anything can be written over it,
    /// so its readings can still be recovered. Returns the new name.
    public static func setAside(in directory: URL, at now: Date) throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stem = "co2-sessions-unreadable-\(formatter.string(from: now))"
        var name = "\(stem).json"
        var attempt = 1
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            attempt += 1
            name = "\(stem)-\(attempt).json"
        }
        try FileManager.default.moveItem(at: directory.appendingPathComponent(fileName), to: directory.appendingPathComponent(name))
        return name
    }

    public static func data(_ sessions: [CO2Session]) throws -> Data {
        try JSONCoding.encoder().encode(CO2SessionsDocument(sessions: sessions.sorted { $0.startedAt < $1.startedAt }))
    }

    /// Review of task 98, must fix: the keys that stay on the iPad. `startClock` (the iPad's boot id and its seconds since
    /// it started) is only for the iPad's own clock check; the privacy manifest lets only differences of the boot time
    /// leave it, so the file sent to the lab and the export's copy leave it out. `clockMovedSeconds`, a difference, goes.
    public static let keysKeptOnTheIPad: Set<String> = ["startClock"]

    /// The file as it leaves the iPad (the export): every session without its steady clock mark.
    public static func dataToSend(_ sessions: [CO2Session]) throws -> Data {
        try data(sessions.map { session in
            var sent = session
            sent.startClock = nil
            return sent
        })
    }

    public static func save(_ sessions: [CO2Session], to directory: URL) throws {
        try FileStore().writeAtomically(data: try data(sessions), to: directory.appendingPathComponent(fileName))
    }
}
