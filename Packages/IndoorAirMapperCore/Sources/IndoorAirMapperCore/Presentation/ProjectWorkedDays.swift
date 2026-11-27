import Foundation

/// Task 123: the first and last moment something was done, as two dates. Shown as local calendar days.
public struct WorkedDays: Equatable, Hashable, Sendable {
    public var first: Date
    public var last: Date

    /// The earlier of the two dates comes first, whichever order they are given in.
    public init(first: Date, last: Date) {
        self.first = min(first, last)
        self.last = max(first, last)
    }

    /// Nil for no dates.
    public init?(_ dates: some Sequence<Date>) {
        var lowest: Date?
        var highest: Date?
        for date in dates {
            lowest = min(lowest ?? date, date)
            highest = max(highest ?? date, date)
        }
        guard let lowest, let highest else { return nil }
        self.init(first: lowest, last: highest)
    }

    public func including(_ other: WorkedDays) -> WorkedDays {
        WorkedDays(first: min(first, other.first), last: max(last, other.last))
    }
}

/// Task 123 (the owner, 2026-11-27: "change it to be inclusive of all days the project was edited, like november
/// 24-27"): wherever a project's date shows, it shows the days the project was worked on, from the earliest to the
/// latest. The days come from the project's own date, every room's created date, and every date a room's files store
/// for something done in it: the room's last change and scan, vents, samplers, pictures, measurements, vents set aside,
/// CO2 readings (start, stop, the log read), and opening states (when they were recorded). The typed date stays stored
/// and editable as it is; this only changes what is shown.
///
/// A day on which something was only deleted leaves no date behind, so it doesn't count.
public enum ProjectWorkedDays {
    /// Every date a room stores for something done in it, from room.json, annotations.json, co2-sessions.json and
    /// opening-states.json.
    public static func room(_ room: RoomRecord, annotations: RoomAnnotations? = nil, co2Sessions: [CO2Session] = [],
                            openingLog: OpeningStateLog? = nil) -> WorkedDays {
        var dates: [Date] = [room.createdAt, room.updatedAt]
        if let scanned = room.scanCompletedAt { dates.append(scanned) }
        if let annotations {
            for sampler in annotations.samplers { dates += [sampler.createdAt, sampler.updatedAt] }
            for vent in annotations.hvac { dates += [vent.createdAt, vent.updatedAt] }
            dates += annotations.photos.map(\.capturedAt)
            dates += annotations.measurements.map(\.createdAt)
            dates += annotations.referencePoints.map(\.createdAt)
            dates += annotations.rejectedHVACCandidates.map(\.rejectedAt)
        }
        for session in co2Sessions {
            dates.append(session.startedAt)
            if let stopped = session.stoppedAt { dates.append(stopped) }
            if let read = session.logReadAt { dates.append(read) }
        }
        if let openingLog { dates += openingLog.entries.map(\.recordedAt) }
        // Never nil: the room's created date is always there.
        return WorkedDays(dates) ?? WorkedDays(first: room.createdAt, last: room.createdAt)
    }

    /// The project's own date and every room's days.
    public static func project(_ project: Project, rooms: [WorkedDays]) -> WorkedDays {
        rooms.reduce(WorkedDays(first: project.date, last: project.date)) { $0.including($1) }
    }

    /// "November 24, 2026" for one day (as before), "November 24-27, 2026", "November 30-December 2, 2026",
    /// "December 30, 2026-January 2, 2027". The locale gives the month names and their order; in English the days are
    /// joined by a plain hyphen with no spaces. Never an em dash.
    public static func text(_ days: WorkedDays, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        joined(days, calendar: calendar, locale: locale, englishJoin: "-")
    }

    /// What VoiceOver reads: "November 24 to 27, 2026" in English, so the hyphen isn't read as minus. Other languages
    /// read what is shown.
    public static func spokenText(_ days: WorkedDays, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        joined(days, calendar: calendar, locale: locale, englishJoin: " to ")
    }

    private static func joined(_ days: WorkedDays, calendar: Calendar, locale: Locale, englishJoin: String) -> String {
        if calendar.isDate(days.first, inSameDayAs: days.last) {
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).year().month(.wide).day()
            return days.first.formatted(style)
        }
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateTemplate = "yMMMMd"
        let text = formatter.string(from: days.first, to: days.last)
        // The locale's own separator: an en dash, often with thin spaces around it.
        let separator = "\\s*[\\u2012\\u2013\\u2014\\u2015-]\\s*"
        if locale.language.languageCode == .english {
            return text.replacingOccurrences(of: separator, with: englishJoin, options: .regularExpression)
        }
        return text.replacingOccurrences(of: "\u{2014}", with: "\u{2013}")
    }
}
