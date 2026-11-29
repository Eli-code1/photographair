import Foundation

/// Task 89: the words of the room's CO2 row and of its page. "Sensor" and "reading" are the
/// words; nothing names the radio, and only the page's one line and the closed infection estimate speak of viruses.
public enum CO2SessionText {
    public static let rowTitle = "CO2"
    public static let pageTitle = "CO2"
    public static let pageLine = "CO2 shows how breath builds up and clears in the room. It doesn't show where viruses are."
    public static let startReading = "Start a Reading"
    public static let start = "Start"
    public static let cancel = "Cancel"
    public static let stop = "Stop"
    public static let sensorSection = "Sensor"
    public static let noSensorInRange = "No sensor seen yet: keep the iPad within a few meters of the Aranet4 and give it a minute."
    public static let placeSection = "Where it sits"
    public static let placeWithCamera = "Place with the Camera"
    public static let placeAgain = "Place Again"
    public static let placedWithCamera = "Placed with the camera"
    /// The label of a placed sensor's marker in the 3D review, and its switch in the Show menu.
    public static let sensorMarker = "CO2 sensor"
    public static let sensorMarkersLayer = "CO2 sensors"
    public static let notPlaced = "Not placed"
    /// Task b80: the button for the same answer, in Title Case as every button is.
    public static let notPlacedButton = "Not Placed"
    /// Task 120 (audit S6): in the order of the camera's guide, which shows the best spot first.
    public static let placeFooter = "Tap Place with the Camera to see the best spot, set the sensor there, then tap Place Here (or choose Not Placed)."
    /// Build 78: under a Place with the camera that's off, so the off button says why.
    public static let placeNeedsScan = "Scan the room first to mark the sensor's place and get the air exchange."
    /// The room has a scan with its size, but no map to place in. A new scan of a room with marks in it
    /// is a new room, so these words don't say "scan the room again".
    public static let placeNeedsNewScan = "Mark the sensor's place after a new scan of this room."
    public static func placeFooter(canPlaceWithCamera: Bool, hasRoomSize: Bool) -> String {
        guard !canPlaceWithCamera else { return placeFooter }
        return hasRoomSize ? placeNeedsNewScan : placeNeedsScan
    }
    public static let height = "Meters from the floor"
    public static let notes = "Anything about this reading"
    // The start sheet's headers: Start needs a sensor and a place, the rest can stay empty.
    public static let sensorHeader = "Sensor (required)"
    public static let placeHeader = "Where it sits (required)"
    public static let heightHeader = "Height (optional)"
    public static let notesHeader = "Notes (optional)"
    public static let readingNow = "Reading now"
    public static let pastReadings = "Past readings"
    public static let noPastReadings = "None yet"
    public static let readingTheLog = "Reading the sensor's log"
    /// Task b85: the same line once the sensor has said how much it holds.
    public static func readingTheLog(percent: Int) -> String {
        "Reading the sensor's log: \(min(max(percent, 0), 100)) percent"
    }
    /// Every minute had gone before the iPad got there.
    public static let logGone = "The sensor no longer holds this reading's minutes."
    public static let sessionsSetAside = "This room's earlier CO2 readings couldn't be opened: they're kept on the iPad in a separate file."
    /// Audit SENS-4: the sensor logged less often than every minute (its setup didn't run or didn't work).
    public static let whyNotSensorInterval = "Keep the sensor near the iPad when you start the next reading, so the app can set it to log every minute: this sensor logged less often, which is too few readings for the air exchange."
    /// Audit CO2UI-14: the height box holds text that is no height (`CO2HeightField.issue`).
    public static let heightNotRead = "Type the height in meters, for example 1.2 (the reading saves no height until then)."
    /// Audit SENS-8: the iPad's clock was set to another time while the reading ran.
    public static let whyNotClockChanged = "Start a new reading to get the air exchange: the iPad's clock was changed during this one, so the app can't tell which of the sensor's minutes belong to it."
    /// Audit CO2UI-7: a save of the room's CO2 files failed (`CO2SaveWatch`).
    public static let notSaved = "Free some space on the iPad if it's nearly full: it couldn't save this room's CO2 reading just now, and it tries again with the next change."
    public static let sessionsNotOpened = "Leave this page and come back to see this room's CO2 readings: the iPad couldn't open them just now."
    public static let gettingSensorReady = "Getting the sensor ready"
    public static let setupNotDone = "The sensor didn't get set up this time. Stay within a few meters of it and tap Try Again."
    public static let tryAgain = "Try Again"
    /// Audit CO2UI-13: a second failed setup of the same sensor (an old firmware can't share its readings).
    public static let setupMayNeedUpdate = "Update the sensor in the Aranet app if this keeps happening: it may be too old to share its readings. You can still start the reading (its minutes come from the sensor's log)."
    /// Review of task 93, F4: the same, when the sensor still logs less often than every minute.
    public static let setupMayNeedUpdateNoAir = "Update the sensor in the Aranet app if this keeps happening: it may be too old to share its readings. You can still start the reading, but it gives no air exchange until the sensor logs every minute."
    /// The line after a failed setup: Try Again first, then what may be wrong.
    public static func setupNotDoneLine(failedTries: Int, reportedIntervalSeconds: Int? = nil) -> String {
        guard failedTries >= 2 else { return setupNotDone }
        return (reportedIntervalSeconds ?? 0) > CO2SessionRules.expectedIntervalSeconds ? setupMayNeedUpdateNoAir : setupMayNeedUpdate
    }
    /// While the chart waits for minutes the sensor is keeping.
    public static let runningAway = "The sensor keeps reading while you're away: the chart fills in when you're back near it."
    public static let freshAirTapToWorkOut = "Air exchange: tap to work it out"
    /// Build 84: what a running reading still needs, by the free-background method (`CO2ReadingCoach`). A look, so it
    /// never says the air exchange will come out. CO2 that drifts in an occupied room can't give one.
    public static let coachNeedsEmptyRoom = "CO2 hasn't fallen in an empty room yet, so the app can't work out the air exchange."
    /// A fall still going on: it may be a window, so it says "if".
    public static let coachFallUnderWay = "CO2 is falling, so if everyone has left, the app needs about \(CO2ReadingCoach.emptyRoomHours) hours of it to work out the air exchange."
    /// The same past those hours, in a room whose air changes slowly (b87 fix round 1, N1).
    public static let coachFallNeedsALittleLonger = "CO2 is still falling slowly, so if everyone has left, the app needs a little more of it to work out the air exchange."
    /// The same sentence as `airNeedsScan`: one sentence for one thing (the voice pass of build 79).
    public static let coachNeedsScan = airNeedsScan
    /// On the sheet, when placing with the camera can't happen.
    public static let couldNotPlace = "The iPad couldn't confirm its place in the room, so the sensor stays not placed. You can still start the reading."
    /// The same try, for a sensor that already has its place from before.
    public static let couldNotPlaceAgain = "The iPad couldn't confirm its place in the room, so the sensor keeps the place you marked before. You can still start the reading."
    /// Task 104, the guide's first version: the placing screen's one button. "Aim at the CO2 sensor" is gone (it asked
    /// for the sensor before the person knew where it goes); the guide's lines are `CO2GuideText`.
    public static let placeHere = CO2GuideText.placeHere
    public static let chartTitle = "CO2 over time"
    public static let airSection = "Air exchange"
    public static let airFooter = "Say who was there and when that changed. It's for a closed-off room: in an open area, the scan's size isn't all the air."
    public static let airCleanerToggle = "An air cleaner was running"
    public static let airCleanerLine = "An air cleaner removes particles but not CO2, so this number leaves out what it cleans."
    /// Audit H6: beside the answer when the scan gave only a rough room size (`RoomDimensions.volumeIsApproximate`).
    public static let roughRoomSizeLine = "The scan gave only a rough size for this room (its walls leave a gap, differ in height, or the floor was missed), so this number is rough too."
    // Asked about a fall of the CO2 once the reading is over. It doesn't lean on an answer: an open window and an emptied room make the same fall.
    public static let fallEveryoneLeft = "Everyone Left"
    public static let fallAirChanged = "A Window, Door, or Fan Changed"
    public static let fallNeither = "Neither"
    public static let peopleAtStart = "People at the start"
    public static let peopleChange = "People changed at"
    public static let addPeopleChange = "Add a Change in People"
    public static let addAirChange = "Add a Window, Door, or Fan Change"
    public static let airChangedAt = "Window, door, or fan changed at"
    public static let remove = "Remove"
    public static let workOutAir = "Work Out the Air Exchange"
    public static let workingOutAir = "Working out the air exchange"
    public static let airNeedsScan = "Scan the room first: the air exchange depends on its size."
    public static let airNeedsReadings = "This reading is too short: read for at least \(CO2AirRules.promisedMinutes) minutes, then try again."
    public static let airNeedsPeople = "Add at least one person: the air exchange estimate needs someone breathing in the room."
    /// Work out refused with the people entered: the readings fit too wide a range of fresh air (task b85: says
    /// first that there's no fresh air, then why, then what to do next time).
    public static let airNeedsChange = "The app couldn't work out the air exchange: these readings fit too wide a range to give one number. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left."
    /// A marked change leaves too few minutes beside it for its own number.
    public static let airNeedsLongerStretch = "A window, door, or fan change leaves too few minutes on one side: remove it, or read longer."
    /// When the form no longer says what the answer was worked out from.
    public static let airStale = "You've changed the people, times, or air cleaner since this was worked out, so tap \(workOutAir) to update it."
    /// The room was scanned again after the number was worked out.
    /// Review of task 92, M1: the size can change without a new scan (task 92 changed the volume rule).
    public static let airStaleRoomSize = "The room's size has changed since this was worked out, so tap \(workOutAir) to update it."
    // In place of the form, when it can't work.
    /// Task b85: the owner read "Read again while people come in or leave: CO2 barely moved in this one" on a reading
    /// that stayed at 839 to 904 ppm, and still didn't know there was no fresh air, or why. So it says that first,
    /// then why with the reading's own swing (the fit's: highest less lowest of the running median of the kept
    /// minutes) and the swing the fit needs, then what to do next time.
    public static func whyNotBarelyMoved(swingPPM: Double) -> String {
        "The app couldn't work out the air exchange: CO2 changed by only \(Int(swingPPM.rounded())) ppm, and it needs to rise or fall by at least "
            + "\(Int(CO2AirRules.minimumSwingPPM)) ppm to show how fast the air changes. Next time, close the door and leave the room for about 2 hours with the sensor running, and mark when you left."
    }
    /// The same sentence as `airNeedsScan`.
    public static let whyNotScan = airNeedsScan
    // The chart.
    /// Fix round 2 (the re-review's N4): the shading is the sensor's settle and the session's own checks; the new
    /// method's set-asides aren't shaded, and the answer says so in its own lines. So the legend promises no more.
    public static let shadedNote = "Shaded minutes are left out."
    public static let airChangedMark = "Air changed"
    public static let outdoorAir = "Outdoor air (about \(Int(CO2ChartRules.outdoorPPM.rounded())))"
    /// The fall was levelling off well above outdoor air, so no number.
    /// Task b85: the owner answered Everyone Left while they stayed, and "someone may still have been there" didn't
    /// say what to change. So the line says where the fall levelled off (`Estimate.levelsOffAtPPM`, to the nearest
    /// 10 ppm) and which row to change.
    public static func airMayStillHavePeople(levelPPM: Double) -> String {
        "CO2 leveled off around \(Int((levelPPM / 10).rounded()) * 10) ppm, well above outdoor air (about \(Int(Caimira.CO2DataModel.atmosphereConcentration.rounded()))), "
            + "so someone was likely still in the room. If someone stayed, set the people row where CO2 started falling to how many stayed (not 0), then tap \(workOutAir)."
    }

    /// The line for a number that doesn't fit the readings: where it levelled off when that's why. Since task b85j no
    /// screen shows a CAiMIRA number or its doubt (the owner's decision A); kept with its tests for now (task b86, M3).
    public static func doubtLine(_ estimate: CO2SessionAir.Estimate) -> String {
        estimate.levelsOffAtPPM.map(airMayStillHavePeople(levelPPM:)) ?? airLooksOff
    }
    public static let airNeedsFewerChanges = "This reading can't tell the air exchange apart on each side of a window, door, or fan change: try removing one."
    public static let airNotWorkedOut = "The air exchange couldn't be worked out this time: check the people and times, then try again."
    /// On a row the room's log filled in.
    public static let fromRoomLog = "From this room's log"
    public static let airLooksOff = "These numbers don't fit the readings well, so don't lean on them. Check the people and times."
    public static let airModelFooter = "Estimated with a version of CERN's CAiMIRA model. CERN hasn't reviewed this app."
    /// Build 79: under the room's fresh air on the Airflow tab of Review in 3D, it opens the reading it came from.
    public static let viewReading = "View CO2 Reading"

    // The infection estimate, behind a closed group. CERN says the number is for comparing, not an absolute risk:
    // docs/CAIMIRA.md.
    public static let betaLabel = "Infection estimate (beta)"
    /// Task b86 (the owner, 2026-11-06): the small tag beside the CO2 row and the CO2 page's title, the same word as
    /// `betaLabel`. Information, not a button.
    public static let betaTag = "Beta"
    public static let betaNotSafety = "A low number doesn't mean no risk, and it can't tell you whether this room is safe. Use it to compare rooms and changes, like more fresh air. Nobody here is known to be infected."
    public static let betaAssumes = "It assumes people seated, talking a third of the time, no masks, the original virus, and room air only (nobody face to face). It leaves out touching surfaces and other ways of catching it, and it's only as good as what you entered."
    public static let betaCERNSays = "CERN says CAiMIRA hasn't been reviewed, approved or certified by health authorities, that its absolute risk is uncertain, and that it's provided as is, with no warranty. CERN can't advise on medical questions, and this isn't medical advice."
    /// Task b86: since b85j the estimate takes the app's own fresh air answer, and only when the air coming in looks
    /// like outdoor air (the old line described CAiMIRA's own fit of the curve).
    public static let betaOurVersion = "PhotographAir uses its own Swift version of the model, with the air exchange it worked out from your reading. It gives a number only when the air coming in looks like outdoor air. CERN hasn't reviewed or endorsed this app."
    public static let betaCitation = "Henriques et al. 2022, Interface Focus 12:20210076. CAiMIRA is open source (Apache 2.0, Copyright 2020 CERN)."
    /// What follows `riskLine` when the group is open, in order.
    public static let betaLines = [betaNotSafety, betaAssumes, betaCERNSays, betaOurVersion, betaCitation]

    // Build 105 (the owner's choice Y, 2026-11-28): the estimate is a band in a white row with its caveats right under
    // it, and the background moves to a page of its own, one tap away.
    public static let estimateRowLabel = "One other person catching it"
    /// The band, never a precise percent (docs/CAIMIRA.md).
    public static func riskBand(percent: Double) -> String {
        switch percent {
        case ..<1: return "Fewer than 1 in 100"
        case ..<5: return "1 to 5 in 100"
        case ..<20: return "5 to 20 in 100"
        default: return "More than 20 in 100"
        }
    }
    /// Kind information: what the band means, and that it is no verdict, under the row.
    public static let estimateFooter = "If one person here had COVID, this is the chance for one other person sharing this room's air for this time. A low number doesn't mean no risk, and it can't tell you whether this room is safe. Use it to compare rooms and changes, like more fresh air. This isn't medical advice."
    public static let aboutEstimateLink = "About This Estimate"
    public static let aboutEstimateTitle = "About This Estimate"
    public static let caimiraLicenseLink = "CAiMIRA License"
    /// The page's headings and paragraphs: every line the closed group had, in the same order.
    public static let aboutEstimateSections: [(heading: String, text: String)] = [
        ("What it means", betaNotSafety), ("What it assumes", betaAssumes), ("What CERN says", betaCERNSays),
        ("This app's version", betaOurVersion), ("Source", betaCitation),
    ]

    public static let aboutCaimiraLink = "About CAiMIRA"
    public static let aboutCaimiraURL = URL(string: "https://caimira.docs.cern.ch/root/about/")!
    public static let paperLink = "The Paper"
    public static let paperURL = URL(string: "https://doi.org/10.1098/rsfs.2021.0076")!

    static func oneDecimal(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimumIntegerDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "110", "5.7", "1,200": two significant figures. The exact value stays in the file.
    static func twoFigures(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.usesSignificantDigits = true
        formatter.maximumSignificantDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "About 2.7 air changes an hour".
    public static func airHeadline(airChangesPerHour: Double) -> String {
        "About \(oneDecimal(airChangesPerHour)) air changes an hour"
    }

    /// How often the room gets a room's worth of fresh air, in everyday terms, with no verdict: "A room's worth of
    /// fresh air about every 22 minutes." The owner (build 79): the liters a second aren't relevant on a screen, so
    /// they stay in the file. No fresh air at all gives no line: the headline says it.
    public static func airDetail(airChangesPerHour: Double) -> String? {
        guard airChangesPerHour > 0 else { return nil }
        let minutes = 60 / airChangesPerHour
        let every: String
        if minutes >= 120 {
            every = "about every \(Int((minutes / 60).rounded())) hours"
        } else {
            let whole = max(Int(minutes.rounded()), 1)
            every = whole == 1 ? "about every minute" : "about every \(whole) minutes"
        }
        return "A room's worth of fresh air \(every)."
    }

    /// One line for each number of the fit. With more than one, each says the times it's for. Like `doubtLine`, no
    /// screen shows it since task b85j.
    public static func airAnswerLines(air: CO2SessionAir, minutes: [CO2SessionMinute], timeZone: TimeZone = .current) -> [CO2AirAnswerLine] {
        guard let estimate = air.estimate else { return [] }
        let stretches = CO2AirRules.stretches(minutes: minutes, airChangedAt: air.airChangedAt)
        let labeled = stretches.count == estimate.airChangesPerHour.count && stretches.count > 1
        return estimate.airChangesPerHour.enumerated().map { index, airChanges in
            let plain = airHeadline(airChangesPerHour: airChanges)
            let headline = labeled ? "\(clockRange(from: stretches[index].start, to: stretches[index].end, timeZone: timeZone)): about \(oneDecimal(airChanges)) air changes an hour" : plain
            return CO2AirAnswerLine(headline: headline, detail: airDetail(airChangesPerHour: airChanges))
        }
    }

    /// Audit CO2UI-16: the words stay English (the app's), the hour follows the iPad's 12 or 24 hour setting, as the
    /// titles and the date pickers do.
    static func clockFormatter(_ format: String, _ timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = uses24HourClock(locale)
            ? format.replacingOccurrences(of: "h:mm a", with: "HH:mm").replacingOccurrences(of: "h:mm", with: "HH:mm")
            : format
        return formatter
    }

    /// Whether the locale shows the hour from 0 to 23 (its preferred hour symbol has no AM and PM).
    static func uses24HourClock(_ locale: Locale) -> Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "h a").contains("a")
    }

    /// "8:02 to 8:29 AM", "11:30 AM to 12:30 PM", "Fri 11:30 PM to Sat 12:30 AM".
    public static func clockRange(from: Date, to: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard calendar.isDate(from, inSameDayAs: to) else {
            let full = clockFormatter("EEE h:mm a", timeZone)
            return "\(full.string(from: from)) to \(full.string(from: to))"
        }
        let time = clockFormatter("h:mm a", timeZone)
        let sameHalf = clockFormatter("a", timeZone).string(from: from) == clockFormatter("a", timeZone).string(from: to)
        return "\((sameHalf ? clockFormatter("h:mm", timeZone) : time).string(from: from)) to \(time.string(from: to))"
    }

    /// "CO2 started falling around 2:10. What happened?", with as much of the clock as the reading needs.
    public static func fallQuestion(at time: Date, readingFrom start: Date, to stop: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let format: String
        if !calendar.isDate(start, inSameDayAs: stop) {
            format = "EEE h:mm a"
        } else if clockFormatter("a", timeZone).string(from: start) != clockFormatter("a", timeZone).string(from: stop) {
            format = "h:mm a"
        } else {
            format = "h:mm"
        }
        return "CO2 started falling around \(clockFormatter(format, timeZone).string(from: time)). What happened?"
    }

    /// The form's line when the fit would refuse this reading whoever was there.
    public static func whyNotLine(_ refusal: CO2AirRules.Refusal, minutes: [CO2SessionMinute]) -> String {
        let promise = "Read for at least \(CO2AirRules.promisedMinutes) minutes to get the air exchange"
        switch refusal {
        case .noRoomSize: return whyNotScan
        case .tooLittleChange: return whyNotBarelyMoved(swingPPM: CO2AirRules.swingPPM(CO2AirRules.keptReadings(minutes).map(\.ppm)))
        case .noPeople: return airNeedsPeople
        case .airChangesTooClose: return airNeedsLongerStretch
        case .airChangesNotPinned: return airNeedsFewerChanges
        case .sensorInterval: return whyNotSensorInterval
        case .clockChanged: return whyNotClockChanged
        case .tooFewReadings:
            guard minutes.count >= CO2AirRules.promisedMinutes else { return "\(promise): this one ran \(minutes.count)." }
            return "\(promise): only \(CO2AirRules.keptReadings(minutes).count) of this one's minutes could be used."
        }
    }

    /// What the page says when the fit refused.
    public static func refusalLine(_ refusal: CO2AirRules.Refusal) -> String {
        switch refusal {
        case .noRoomSize: return airNeedsScan
        case .noPeople: return airNeedsPeople
        case .tooLittleChange: return airNeedsChange
        case .tooFewReadings: return airNeedsReadings
        case .airChangesTooClose: return airNeedsLongerStretch
        case .airChangesNotPinned: return airNeedsFewerChanges
        case .sensorInterval: return whyNotSensorInterval
        case .clockChanged: return whyNotClockChanged
        }
    }

    /// The saved reason, in words. Anything but a known refusal never says "too short".
    public static func savedRefusalLine(_ saved: String?) -> String? {
        guard let saved else { return nil }
        return CO2AirRules.Refusal(rawValue: saved).map(refusalLine) ?? airNotWorkedOut
    }

    /// Where a reading's log stands while it waits: what to do, and by when, from the sensor's own limit.
    public static func logWaits(session: CO2Session, now: Date, timeZone: TimeZone = .current) -> String {
        let lastSafe = CO2LogLimit.lastSafeDate(for: session)
        guard now < lastSafe else { return "Bring the iPad near the sensor and open this room soon. The sensor is starting to lose this reading's earliest minutes." }
        return "Bring the iPad near the sensor and open this room by \(clockFormatter("EEE, MMM d 'at' h:mm a", timeZone).string(from: lastSafe)), so the app can copy this reading's minutes from the sensor."
    }

    /// Build 84, on a reading's row and its page: "It stopped by itself on Sat, Nov 14 at 3:12 PM, when the sensor's
    /// memory was full." Nil for a reading the person stopped, and while it runs.
    public static func stoppedByItselfLine(_ session: CO2Session, timeZone: TimeZone = .current) -> String? {
        guard session.stoppedBySensorLimit == true, let stop = session.stoppedAt else { return nil }
        return "It stopped by itself on \(stopDate(stop, timeZone: timeZone)), when the sensor's memory was full."
    }

    /// Build 84, under the next steps once the reminder's time has passed: "It stops by itself on Sat, Nov 14 at
    /// 3:12 PM, when the sensor's memory is full."
    public static func stopsByItselfNote(at date: Date, timeZone: TimeZone = .current) -> String {
        "It stops by itself on \(stopDate(date, timeZone: timeZone)), when the sensor's memory is full."
    }

    /// The log came in late: "The sensor had already lost this reading's earliest minutes, up to 8:12 AM."
    public static func agedOffLine(before date: Date, timeZone: TimeZone = .current) -> String {
        "The sensor had already lost this reading's earliest minutes, up to \(clockFormatter("EEE, MMM d 'at' h:mm a", timeZone).string(from: date))."
    }

    /// "20 people", "1 person".
    public static func peopleLabel(_ count: Int) -> String {
        count == 1 ? "1 person" : "\(count) people"
    }

    public static func sensorLine(_ sensorID: String) -> String {
        "\(sensorSection): \(sensorID)"
    }

    /// "Mon, Jan 18 at 8:00 AM": the date to come back by.
    public static func stopDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        clockFormatter("EEE, MMM d 'at' h:mm a", timeZone).string(from: date)
    }

    /// Only when something real was left out, never the settle: "4 minutes left out: someone breathed on the sensor."
    public static func leftOutLine(_ quality: CO2SessionQuality) -> String? {
        guard quality.flagged > 0 else { return nil }
        let reasons = [(quality.stuck, "the sensor kept repeating one reading"), (quality.moved, "the sensor was moved"),
                       (quality.breath, "someone breathed on the sensor")]
            .filter { $0.0 > 0 }
            .map(\.1)
        let said: String
        // Past the settle, a minute that's not kept was flagged for one of these, or has no reading.
        switch (reasons.count, quality.gap > 0) {
        case (0, _): said = "the sensor has no reading for them"
        case (_, true): said = reasons.joined(separator: ", ") + ", and some have no reading"
        case (1, false), (2, false): said = reasons.joined(separator: " and ")
        default: said = reasons.dropLast().joined(separator: ", ") + ", and " + (reasons.last ?? "")
        }
        return "\(quality.flagged == 1 ? "1 minute" : "\(quality.flagged) minutes") left out: \(said)."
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
        rooms > 1 ? "Stop Those and Start Here" : "Stop That One and Start Here"
    }

    public static func rowValue(sessions: Int, running: Bool) -> String {
        if running { return readingNow }
        switch sessions {
        case 0: return noPastReadings
        case 1: return "1 reading"
        default: return "\(sessions) readings"
        }
    }

    /// "1.2 m up", or nothing when no height was given. How it was placed is not said: the owner found
    /// "placed with the camera" neither relevant nor important on this screen (2026-11-06).
    public static func placement(_ placement: CO2SensorPlacement) -> String? {
        // Task b92: a height that rounds to zero (a spot a hair below the floor, or a saved -0) shows "0 m up".
        placement.heightMeters.map { "\(meters(abs($0) < 0.005 ? 0 : $0)) m up" }
    }

    static func meters(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// "3 days 1 h", "2 h 10 min", "45 min", "1 h".
    public static func duration(minutes: Int) -> String {
        if minutes >= 24 * 60 {
            let days = minutes / (24 * 60)
            let left = minutes % (24 * 60) / 60
            let word = days == 1 ? "1 day" : "\(days) days"
            return left == 0 ? word : "\(word) \(left) h"
        }
        let hours = minutes / 60
        let rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest) min"
        case (_, 0): return "\(hours) h"
        default: return "\(hours) h \(rest) min"
        }
    }

    /// For the flight recorder, never a screen: "2 h 10 min, 118 minutes kept, 7 flagged: moved 5, breath 2".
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
        let running = CO2Session(roomID: UUID(), sensorID: "Aranet4 12345", purpose: .spotReading, startedAt: Date(timeIntervalSince1970: 0), placement: .notPlaced(heightMeters: nil), notes: "")
        let answer = CO2AirAnswerLine(headline: airHeadline(airChangesPerHour: 2.7), detail: airDetail(airChangesPerHour: 2.7))
        let quality = CO2SessionQuality(minutesRun: 130, settling: 5, kept: 118, flagged: 7, stuck: 0, moved: 5, breath: 2, gap: 0)
        var stoppedByItself = running
        stoppedByItself.stoppedAt = CO2LogLimit.lastSafeDate(for: running)
        stoppedByItself.stoppedBySensorLimit = true
        return [rowTitle, pageTitle, pageLine, startReading, start, cancel, stop, sensorSection, sensorLine("Aranet4 12345"), noSensorInRange, placeSection, placeWithCamera,
         placeAgain, placedWithCamera, sensorMarker, sensorMarkersLayer, notPlaced, notPlacedButton, placeFooter, placeNeedsScan, placeNeedsNewScan, height, notes, sensorHeader, placeHeader, heightHeader, notesHeader, readingNow, pastReadings, noPastReadings,
         sessionsSetAside, sessionsNotOpened, notSaved, heightNotRead, whyNotSensorInterval, whyNotClockChanged, readingTheLog, readingTheLog(percent: 40), logWaits(session: running, now: Date(timeIntervalSince1970: 300)), logWaits(session: running, now: Date(timeIntervalSince1970: 400_000)), logGone, agedOffLine(before: Date(timeIntervalSince1970: 300)), logWaitingReminder, coachNeedsScan, gettingSensorReady, setupNotDone, setupMayNeedUpdate, setupMayNeedUpdateNoAir, tryAgain, runningAway, freshAirTapToWorkOut, coachNeedsEmptyRoom, coachFallUnderWay, coachFallNeedsALittleLonger, couldNotPlace, couldNotPlaceAgain,
         nextStepsHeading, nextLeaveTheSensor, nextKeepTheDoorClosed, nextLetItRun, nextLeaveTheRoom, nextKeepItEmpty, nextKeepItEmptyALittleLonger, nextEnough, nextStopWheneverYouLike, nextStopSoon, nextLostSome, nextStopToKeepTheRest, logReminder(afterSeconds: 3 * 24 * 3600, stopsAt: Date(timeIntervalSince1970: 302_400)), placeHere, chartTitle,
         ppmAxis, timeAxis, airSection, airFooter, airCleanerToggle, airCleanerLine, roughRoomSizeLine, fallEveryoneLeft, fallAirChanged, fallNeither,
         fallQuestion(at: Date(timeIntervalSince1970: 300), readingFrom: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3600)), peopleAtStart, peopleChange, addPeopleChange, addAirChange, airChangedAt, remove,
         workOutAir, workingOutAir, airNeedsScan, airNeedsReadings, airNeedsPeople, airNeedsChange, airNeedsLongerStretch, airNeedsFewerChanges, airNotWorkedOut, airMayStillHavePeople(levelPPM: 900), fromRoomLog, airStale, airStaleRoomSize, whyNotBarelyMoved(swingPPM: 32), whyNotScan, whyNotLine(.tooFewReadings, minutes: []),
         airLooksOff, airModelFooter, betaLabel, betaTag, aboutCaimiraLink, paperLink, answer.headline, answer.detail ?? "", "1.1, then 3.0 air changes an hour",
         shadedNote, airChangedMark, outdoorAir, peopleLabel(20), riskLine(percent: 3), legendStuck, legendMoved, legendBreath, legendMissing,
         rowValue(sessions: 3, running: false), projectRowReadingNow,
         placement(CO2SensorPlacement(position: CodableVector3(x: 0, y: 1, z: 0), heightMeters: 1.2)) ?? "",
         duration(minutes: 130), leftOutLine(quality) ?? "", viewReading,
         stoppedByItselfLine(stoppedByItself) ?? "", stopsByItselfNote(at: CO2LogLimit.lastSafeDate(for: running))]
            + betaLines
            + [estimateRowLabel, estimateFooter, aboutEstimateLink, aboutEstimateTitle, caimiraLicenseLink]
            + [0.5, 3, 10, 30].map(riskBand(percent:)) + aboutEstimateSections.map(\.heading)
    }
}
