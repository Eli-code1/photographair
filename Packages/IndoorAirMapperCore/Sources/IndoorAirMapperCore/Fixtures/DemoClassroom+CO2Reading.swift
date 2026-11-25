import Foundation

/// Task b103: the demo room's one finished CO2 reading, so someone without the sensor (an App Store reviewer) can see
/// the chart, the air exchange answer and the infection estimate, exactly as a real reading shows them. Every number
/// is made up: the sensor is "Sample sensor", and the notes say so.
public struct DemoCO2Reading: Equatable, Sendable {
    public var session: CO2Session
    public var readings: [CO2Reading]

    public init(session: CO2Session, readings: [CO2Reading]) {
        self.session = session
        self.readings = readings
    }

    /// A room's readings with this one added, or nil when it's already there (its fixed id), so adding it twice
    /// keeps one. The room's other readings stay as they were.
    public func adding(to sessions: [CO2Session], readings existing: [CO2Reading]) -> (sessions: [CO2Session], readings: [CO2Reading])? {
        guard !sessions.contains(where: { $0.id == session.id }) else { return nil }
        let all = (sessions + [session]).sorted { $0.startedAt < $1.startedAt }
        return (all, existing + CO2ReadingsFile.additions(to: existing, adding: readings))
    }
}

extension DemoClassroom {
    /// Not an Aranet4 name, so nobody takes these readings for a real sensor's, and no radio ever looks for it.
    public static let sampleSensorName = "Sample sensor"
    public static let sampleReadingNotes = "A sample reading with made-up numbers, to show what a finished reading looks like."
    /// How long the reading ran. The app's fit reads the fall only after a settle of at least 15 minutes, and
    /// then needs an hour of it (`AirExchangeMethod`), so the people leave after 40 minutes and the fall runs 85.
    public static let sampleReadingMinutes = 125
    public static let samplePeopleLeaveMinute = 40
    /// A class in the room's 24 seats.
    public static let samplePeople = 20
    /// The reading ended this long before the demo was loaded.
    static let sampleEndedMinutesAgo = 60
    /// The made-up room: outdoor air coming in at 430 ppm, two air changes an hour, and the breath of the class
    /// that would hold the room 1,250 ppm above outdoor air. Rise and fall share the one rate, as in a real room.
    static let sampleOutdoorPPM = 430.0
    static let sampleAirChangesPerHour = 2.0
    static let sampleSteadyExcessPPM = 1_250.0

    /// The made-up CO2 at a minute of the reading: up toward the class's level while they're in, then down toward
    /// outdoor air after they leave, with a small wobble of 0 to 2 ppm so it looks like a sensor's.
    static func sampleCO2(atMinute minute: Int) -> Int {
        let ratePerMinute = sampleAirChangesPerHour / 60
        let left = samplePeopleLeaveMinute
        let excess: Double
        if minute < left {
            excess = sampleSteadyExcessPPM * (1 - exp(-ratePerMinute * Double(minute)))
        } else {
            let atLeaving = sampleSteadyExcessPPM * (1 - exp(-ratePerMinute * Double(left)))
            excess = atLeaving * exp(-ratePerMinute * Double(minute - left))
        }
        return Int(sampleOutdoorPPM + excess) + minute % 3
    }

    /// The demo room's reading, nil for a room with no size (the empty room `make(now:)` falls back to), which
    /// could give no answer.
    public static func co2Reading(for bundle: DemoProjectBundle, now: Date) -> DemoCO2Reading? {
        guard let volume = bundle.geometry.dimensions?.volumeCubicMeters, volume > 0 else { return nil }
        do {
            return try co2Reading(roomID: bundle.room.id, volumeCubicMeters: volume, now: now)
        } catch {
            // Only a bad id literal can get here. A fresh id instead would add a second reading at every load.
            AppLog.app.error("Demo Classroom CO2 reading failed to build (\(String(describing: error), privacy: .public)); the demo has no reading.")
            return nil
        }
    }

    /// The reading, ended `sampleEndedMinutesAgo` before `now`, with who was in the room filled in and the fresh air
    /// worked out by the app's own fit, the same steps Work Out takes (`RoomSensorModel.workOutAir`), so the answer
    /// is always what the app would say about these readings.
    static func co2Reading(roomID: UUID, volumeCubicMeters volume: Double, now: Date) throws -> DemoCO2Reading {
        let wholeMinute = (now.timeIntervalSince1970 / 60).rounded(.down) * 60
        let stop = Date(timeIntervalSince1970: wholeMinute - Double(sampleEndedMinutesAgo * 60))
        let start = stop.addingTimeInterval(-Double(sampleReadingMinutes * 60))
        // Fixed, so loading the demo again finds the reading already there.
        let id = try fixedUUID(FixedID.co2Reading)
        var session = CO2Session(id: id, roomID: roomID, sensorID: sampleSensorName, purpose: .spotReading, startedAt: start,
                                 placement: .notPlaced(heightMeters: 1.1), notes: sampleReadingNotes, sensorIntervalSeconds: 60)
        session.stoppedAt = stop
        session.logReadAt = stop
        let readings = (0..<sampleReadingMinutes).map { minute in
            CO2Reading(time: start.addingTimeInterval(Double(minute * 60)), co2PPM: sampleCO2(atMinute: minute),
                       temperatureCelsius: 21.4 + Double(minute % 4) * 0.1, humidityPercent: 40 + Double(minute % 5) * 0.2,
                       pressureHPa: 1010 + Double(minute % 3) * 0.1, sensorID: sampleSensorName, source: .history, session: .session(id))
        }
        let minutes = CO2SessionRules.minutes(start: start, stop: stop, sensorID: sampleSensorName, readings: readings)
        session.quality = CO2SessionQuality(minutes)

        // Who was in the room, as a person fills in the form: the class at the start, nobody after they left.
        var form = CO2AirForm()
        form.peopleAtStart = samplePeople
        form.peopleRows = [CO2AirForm.PeopleRow(at: start.addingTimeInterval(Double(samplePeopleLeaveMinute * 60)), people: 0, origin: .typed)]
        let air = form.air(startedAt: start)
        let answers = CO2AirExchange.withRisk(CO2AirExchange.answers(session: session, minutes: minutes, air: air, volumeCubicMeters: volume, placement: nil),
                                              air: air, volumeCubicMeters: volume,
                                              hours: CO2AirExchange.exposureHours(air: air, minutes: minutes) ?? CO2AirExchange.readingHours(minutes))
        var saved = CO2SessionAir.workedOut(air, answers: answers, before: nil)
        do {
            saved.estimate = try CO2AirRules.estimate(session: session, minutes: minutes, air: air, volumeCubicMeters: volume)
        } catch {
            saved.refusal = (error as? CO2AirRules.Refusal)?.rawValue ?? CO2AirRules.notWorkedOut
        }
        session.air = saved
        return DemoCO2Reading(session: session, readings: readings)
    }

    /// Writes the reading into the room's folder (`co2-sessions.json` and `co2-readings.csv`) unless it's already
    /// there. True when it was written. A file that can't be read throws, so nothing is written over it.
    @discardableResult
    public static func saveCO2Reading(_ reading: DemoCO2Reading, in directory: URL) throws -> Bool {
        let sessions = try CO2SessionsFile.load(from: directory)
        let readings = try CO2ReadingsFile.load(from: directory)
        guard reading.adding(to: sessions, readings: readings) != nil else { return false }
        // The readings first: a sessions file that names the reading always has its minutes beside it.
        try CO2ReadingsFile.append(reading.readings, to: directory)
        try CO2SessionsFile.save(sessions + [reading.session], to: directory)
        return true
    }
}
