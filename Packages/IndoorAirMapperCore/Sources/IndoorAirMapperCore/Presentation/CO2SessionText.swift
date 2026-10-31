import Foundation

/// Task 89: the words of the room's CO2 row and of its page. "Sensor" and "reading" are the
/// words; nothing names the radio, and nothing speaks of viruses beyond the page's one line.
public enum CO2SessionText {
    public static let rowTitle = "CO2"
    public static let pageTitle = "CO2"
    public static let pageLine = "CO2 shows how breath and fresh air move in the room. It doesn't show where viruses are."
    public static let startReading = "Start a reading"
    public static let start = "Start"
    public static let cancel = "Cancel"
    public static let stop = "Stop"
    public static let sensorSection = "Sensor"
    public static let noSensorInRange = "No sensor seen yet: keep the iPad within a few meters of the Aranet4 and give it a minute."
    public static let placeSection = "Where it sits"
    public static let placeWithCamera = "Place with the camera"
    public static let placeAgain = "Place again"
    public static let placedWithCamera = "Placed with the camera"
    public static let notPlaced = "Not placed"
    public static let placeFooter = "Put the sensor where it will stay, away from faces and vents, then mark it with the camera (or choose Not placed)."
    public static let height = "Height (m)"
    public static let heightFooter = "Measure from the floor to the sensor."
    public static let notes = "Notes"
    public static let readingNow = "Reading now"
    public static let pastReadings = "Past readings"
    public static let noPastReadings = "None yet"
    public static let readingTheLog = "Reading the sensor's log"
    public static let readTheLog = "Read the sensor's log"
    public static let logNotRead = "The sensor's log couldn't be read this time: stay within a few meters of it and tap Read the sensor's log."
    public static let logWaits = "The minutes are kept when the sensor's log is read."
    public static let gettingSensorReady = "Getting the sensor ready"
    public static let setupNotDone = "The sensor didn't get set up this time: stay within a few meters of it and tap Try again."
    public static let tryAgain = "Try again"
    /// The sensor's log holds about 5,040 readings: three and a half days at one a minute.
    public static let youCanGo = "You can go now: leave the sensor where it is and come back within 3 days to tap Stop."
    public static let aimHint = "Aim at the CO2 sensor"
    public static let placeHere = "Place the sensor here"
    public static let chartTitle = "CO2 over time"
    public static let airSection = "Fresh air"
    public static let airFooter = "Fill this in after a reading with people in the room. It works best when the room also gets a stretch with fewer people."
    public static let peopleAtStart = "People at the start"
    public static let peopleChange = "People changed at"
    public static let peopleSection = "People from then on"
    public static let addPeopleChange = "Add a change in people"
    public static let addAirChange = "Add a time the air changed"
    public static let airChangedAt = "Window, door or fan changed"
    public static let remove = "Remove"
    public static let workOutAir = "Work out the fresh air"
    public static let workingOutAir = "Working out the fresh air"
    public static let airNeedsScan = "Scan the room first: the fresh air depends on its size."
    public static let airNeedsReadings = "This reading is too short: read for at least 30 minutes, then try again."
    public static let airNeedsPeople = "Add at least one person: the fit needs someone breathing in the room."
    public static let airNeedsChange = "CO2 barely moved in this reading, so the fresh air can't be told apart from the breathing: read again with people coming in or leaving."
    public static let airLooksOff = "These numbers don't fit the readings well, so don't lean on them: check the people and times."
    public static let airFromModel = "From CERN's CAiMIRA model."
    public static let riskLabel = "If one person here had COVID"
    public static let riskFooter = "A model's estimate for this room and time, with people seated and talking some, no masks. It isn't a measurement."

    /// "2.1 air changes an hour (about 50 L/s)".
    public static func airLine(airChangesPerHour: Double, litersPerSecond: Double) -> String {
        "\(airChangesPerHour.formatted(.number.precision(.fractionLength(1)))) air changes an hour (about \(Int(litersPerSecond.rounded())) L/s)"
    }

    /// "About 3% chance for someone else in the room", "Under 1% chance for someone else in the room".
    public static func riskLine(percent: Double) -> String {
        let chance = percent < 1 ? "Under 1%" : "About \(Int(percent.rounded()))%"
        return "\(chance) chance for someone else in the room"
    }
    public static let ppmAxis = "ppm"
    public static let timeAxis = "Time"

    // The chart's legend (the line is "CO2", `rowTitle`).
    public static let legendSettling = "Settling"
    public static let legendStuck = "Stuck"
    public static let legendMoved = "Moved"
    public static let legendBreath = "Breath"
    public static let legendMissing = "Missing"

    /// The name of a flag in the legend and in the quality line (lower case there).
    public static func name(of flag: CO2MinuteFlag) -> String {
        switch flag {
        case .settling: return legendSettling
        case .stuck: return legendStuck
        case .moved: return legendMoved
        case .breath: return legendBreath
        case .gap: return legendMissing
        }
    }

    /// "None yet", "Reading now", "1 reading", "3 readings".
    public static func rowValue(sessions: Int, running: Bool) -> String {
        if running { return readingNow }
        switch sessions {
        case 0: return noPastReadings
        case 1: return "1 reading"
        default: return "\(sessions) readings"
        }
    }

    /// "Placed with the camera, 1.2 m up", "Not placed, 0.75 m up", "Not placed".
    public static func placement(_ placement: CO2SensorPlacement) -> String {
        let place = placement.isPlaced ? placedWithCamera : notPlaced
        guard let height = placement.heightMeters else { return place }
        return "\(place), \(meters(height)) m up"
    }

    static func meters(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "2 h 10 min", "45 min", "1 h".
    public static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest) min"
        case (_, 0): return "\(hours) h"
        default: return "\(hours) h \(rest) min"
        }
    }

    /// "2 h 10 min, 118 minutes kept, 7 flagged: moved 5, breath 2".
    public static func qualityLine(_ quality: CO2SessionQuality) -> String {
        let run = duration(minutes: quality.minutesRun)
        if quality.kept == 0, quality.flagged == 0 {
            return "\(run), no minutes kept yet: a reading needs \(CO2SessionRules.settleMinutes) minutes to settle"
        }
        let kept = quality.kept == 1 ? "1 minute kept" : "\(quality.kept) minutes kept"
        guard quality.flagged > 0 else { return "\(run), \(kept), none flagged" }
        let reasons = [(CO2MinuteFlag.stuck, quality.stuck), (.moved, quality.moved), (.breath, quality.breath), (.gap, quality.gap)]
            .filter { $0.1 > 0 }
            .map { "\(name(of: $0.0).lowercased()) \($0.1)" }
            .joined(separator: ", ")
        return "\(run), \(kept), \(quality.flagged) flagged: \(reasons)"
    }

    /// Every fixed text and an example of each built one, for the word checks.
    public static var allTexts: [String] {
        [rowTitle, pageTitle, pageLine, startReading, start, cancel, stop, sensorSection, noSensorInRange, placeSection, placeWithCamera,
         placeAgain, placedWithCamera, notPlaced, placeFooter, height, heightFooter, notes, readingNow, pastReadings, noPastReadings,
         readingTheLog, readTheLog, logNotRead, logWaits, gettingSensorReady, setupNotDone, tryAgain, youCanGo, aimHint, placeHere, chartTitle,
         ppmAxis, timeAxis, airSection, airFooter, peopleAtStart, peopleChange, peopleSection, addPeopleChange, addAirChange, airChangedAt, remove,
         workOutAir, workingOutAir, airNeedsScan, airNeedsReadings, airNeedsPeople, airNeedsChange, airLooksOff, airFromModel, riskLabel, riskFooter,
         airLine(airChangesPerHour: 2.1, litersPerSecond: 50), riskLine(percent: 3), legendSettling, legendStuck, legendMoved, legendBreath, legendMissing,
         rowValue(sessions: 3, running: false),
         placement(CO2SensorPlacement(position: CodableVector3(x: 0, y: 1, z: 0), heightMeters: 1.2)),
         qualityLine(CO2SessionQuality(minutesRun: 130, settling: 5, kept: 118, flagged: 7, stuck: 0, moved: 5, breath: 2, gap: 0))]
    }
}
