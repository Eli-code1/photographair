import Foundation

/// Task 89: the words of the room's CO2 row and of its page. "Sensor" and "reading" are the
/// words; nothing names the radio, and only the page's one line and the closed infection estimate speak of viruses.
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
    /// The label of a placed sensor's marker in the 3D review, and its switch in the Show menu.
    public static let sensorMarker = "CO2 sensor"
    public static let sensorMarkersLayer = "CO2 sensors"
    public static let notPlaced = "Not placed"
    public static let placeFooter = "Put the sensor where it will stay, away from faces and vents, then mark it with the camera (or choose Not placed)."
    /// Build 78: under a Place with the camera that's off, so the off button says why.
    public static let placeNeedsScan = "Mark the sensor with the camera after a new scan of this room (or choose Not placed)."
    public static func placeFooter(canPlaceWithCamera: Bool) -> String {
        canPlaceWithCamera ? placeFooter : placeNeedsScan
    }
    public static let height = "Height (m)"
    public static let heightFooter = "Measure from the floor to the sensor."
    public static let notes = "Notes"
    // The start sheet's headers: Start needs a sensor and a place, the rest can stay empty.
    public static let sensorHeader = "Sensor (required)"
    public static let placeHeader = "Where it sits (required)"
    public static let heightHeader = "Height (optional)"
    public static let notesHeader = "Notes (optional)"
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
    /// Under the running reading, so the fresh air can be found before the reading ends.
    public static let runningAirHint = "After \(Int(CO2AirRules.minimumHours * 60)) minutes or more with people coming or going, the app can work out the room's fresh air."
    public static let freshAirTapToWorkOut = "Fresh air: tap to work it out"
    /// What a running reading still needs. A quick look, so it never says the fresh air will come out.
    public static let coachBarelyMoved = "Have someone come in or leave for 15 minutes: CO2 has barely moved, so the app can't work out the fresh air yet."
    public static let coachCanTry = "When you stop, you can try working out the fresh air (it works best with people coming in or leaving)."
    /// On the sheet, when placing with the camera can't happen.
    public static let couldNotPlace = "The iPad couldn't confirm its place in the room, so the sensor stays not placed. You can still start the reading."
    /// The same try, for a sensor that already has its place from before.
    public static let couldNotPlaceAgain = "The iPad couldn't confirm its place in the room, so the sensor keeps the place you marked before. You can still start the reading."
    public static let aimHint = "Aim at the CO2 sensor"
    public static let placeHere = "Place the sensor here"
    public static let chartTitle = "CO2 over time"
    public static let airSection = "Fresh air"
    public static let airFooter = "Fill this in after a reading with people in a closed-off room (in an open area, the scan's size isn't all the air). Mark any time a door or window changed. It works best when the room also gets a stretch with fewer people."
    public static let airCleanerToggle = "An air cleaner was running"
    public static let airCleanerLine = "An air cleaner removes particles but not CO2, so this number leaves out what it cleans."
    public static let peopleAtStart = "People at the start"
    public static let peopleChange = "People changed at"
    public static let peopleSection = "People from then on"
    public static let addPeopleChange = "Add a change in people"
    public static let addAirChange = "Add a window, door, or fan change"
    public static let airChangedAt = "Window, door, or fan changed at"
    public static let remove = "Remove"
    public static let workOutAir = "Work out the fresh air"
    public static let workingOutAir = "Working out the fresh air"
    public static let airNeedsScan = "Scan the room first: the fresh air depends on its size."
    public static let airNeedsReadings = "This reading is too short: read for at least 30 minutes, then try again."
    public static let airNeedsPeople = "Add at least one person: the fresh air estimate needs someone breathing in the room."
    public static let airNeedsChange = "This reading can't tell the fresh air apart from the breathing: read again with people coming in or leaving."
    public static let airLooksOff = "These numbers don't fit the readings well, so don't lean on them. Check the people and times."
    public static let airModelFooter = "Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."

    // The infection estimate, behind a closed group. CERN says the number is for comparing, not an absolute risk:
    // docs/CAIMIRA.md.
    public static let betaLabel = "Infection estimate (beta)"
    public static let betaNotSafety = "A low number doesn't mean no risk, and it can't tell you whether this room is safe. Use it to compare rooms and changes, like more fresh air. Nobody here is known to be infected."
    public static let betaAssumes = "It assumes people seated, talking a third of the time, no masks, the original virus, and room air only (nobody face to face). It leaves out touching surfaces and other ways of catching it, and it's only as good as what you entered."
    public static let betaCERNSays = "CERN says CAiMIRA hasn't been reviewed, approved or certified by health authorities, that its absolute risk is uncertain, and that it's provided as is, with no warranty. CERN can't advise on medical questions, and this isn't medical advice."
    public static let betaOurVersion = "PhotographAir uses its own Swift version of the model and starts the CO2 curve at your first reading, where CAiMIRA starts from outdoor air. CERN hasn't reviewed or endorsed this app."
    public static let betaCitation = "Henriques et al. 2022, Interface Focus 12:20210076. CAiMIRA is open source (Apache 2.0, Copyright 2020 CERN)."
    /// What follows `riskLine` when the group is open, in order.
    public static let betaLines = [betaNotSafety, betaAssumes, betaCERNSays, betaOurVersion, betaCitation]
    public static let aboutCaimiraLink = "About CAiMIRA"
    public static let aboutCaimiraURL = URL(string: "https://caimira.docs.cern.ch/root/about/")!
    public static let paperLink = "The paper"
    public static let paperURL = URL(string: "https://doi.org/10.1098/rsfs.2021.0076")!

    /// "2.1 air changes an hour (about 50 L/s)".
    public static func airLine(airChangesPerHour: Double, litersPerSecond: Double) -> String {
        "\(airChangesPerHour.formatted(.number.precision(.fractionLength(1)))) air changes an hour (about \(Int(litersPerSecond.rounded())) L/s)"
    }

    /// A band and never a precise number: "If one person here had COVID, the model gives 1 to 5 in 100 for one
    /// other person sharing this room's air for this time."
    public static func riskLine(percent: Double) -> String {
        let band: String
        switch percent {
        case ..<1: band = "fewer than 1 in 100"
        case ..<5: band = "1 to 5 in 100"
        case ..<20: band = "5 to 20 in 100"
        default: band = "more than 20 in 100"
        }
        return "If one person here had COVID, the model gives \(band) for one other person sharing this room's air for this time."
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
    // Build 75: one sensor has one running reading across all rooms.
    public static let chooseWhereItSitsFirst = "Choose where it sits first."
    public static let projectRowReadingNow = "CO2: Reading now"

    /// Builds before this rule could leave one sensor reading in more than one room.
    public static func sensorStillReading(inRooms rooms: [String]) -> String {
        let names: String
        switch rooms.count {
        case 0, 1: names = rooms.first ?? "another room"
        case 2: names = "\(rooms[0]) and \(rooms[1])"
        default: names = rooms.dropLast().joined(separator: ", ") + ", and " + rooms[rooms.count - 1]
        }
        let keeping = rooms.count > 1 ? "Stopping them keeps their readings." : "Stopping it keeps its readings."
        return "This sensor is still reading in \(names). \(keeping)"
    }

    public static func stopElsewhereAndStartHere(rooms: Int) -> String {
        rooms > 1 ? "Stop those and start here" : "Stop that one and start here"
    }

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

    /// The line for a running reading. Nil while it's too soon, when the page keeps its usual hint.
    public static func coachLine(_ look: CO2ReadingCoach.Look) -> String? {
        switch look {
        case .tooSoon: return nil
        case .barelyMoved: return coachBarelyMoved
        case .canTry: return coachCanTry
        }
    }

    /// Every fixed text and an example of each built one, for the word checks.
    public static var allTexts: [String] {
        [rowTitle, pageTitle, pageLine, startReading, start, cancel, stop, sensorSection, noSensorInRange, placeSection, placeWithCamera,
         placeAgain, placedWithCamera, sensorMarker, sensorMarkersLayer, notPlaced, placeFooter, placeNeedsScan, height, heightFooter, notes, sensorHeader, placeHeader, heightHeader, notesHeader, readingNow, pastReadings, noPastReadings,
         readingTheLog, readTheLog, logNotRead, logWaits, gettingSensorReady, setupNotDone, tryAgain, youCanGo, runningAirHint, freshAirTapToWorkOut, coachBarelyMoved, coachCanTry, couldNotPlace, couldNotPlaceAgain,
         logReminder(afterSeconds: 3 * 24 * 3600), aimHint, placeHere, chartTitle,
         ppmAxis, timeAxis, airSection, airFooter, airCleanerToggle, airCleanerLine, peopleAtStart, peopleChange, peopleSection, addPeopleChange, addAirChange, airChangedAt, remove,
         workOutAir, workingOutAir, airNeedsScan, airNeedsReadings, airNeedsPeople, airNeedsChange, airLooksOff, airModelFooter, betaLabel, aboutCaimiraLink, paperLink,
         airLine(airChangesPerHour: 2.1, litersPerSecond: 50), riskLine(percent: 3), legendSettling, legendStuck, legendMoved, legendBreath, legendMissing,
         rowValue(sessions: 3, running: false), projectRowReadingNow,
         placement(CO2SensorPlacement(position: CodableVector3(x: 0, y: 1, z: 0), heightMeters: 1.2)),
         qualityLine(CO2SessionQuality(minutesRun: 130, settling: 5, kept: 118, flagged: 7, stuck: 0, moved: 5, breath: 2, gap: 0))]
            + betaLines
    }
}
