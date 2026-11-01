import Foundation

/// The fresh air form of a finished reading: who was there and what changed. The screen and the chart
/// read the same form, so a mark on the chart moves as a row changes.
public struct CO2AirForm: Equatable, Sendable {
    public struct PeopleRow: Equatable, Identifiable, Sendable {
        public let id: UUID
        public var at: Date
        public var people: Int

        public init(id: UUID = UUID(), at: Date, people: Int) {
            self.id = id
            self.at = at
            self.people = people
        }
    }

    public struct TimeRow: Equatable, Identifiable, Sendable {
        public let id: UUID
        public var at: Date

        public init(id: UUID = UUID(), at: Date) {
            self.id = id
            self.at = at
        }
    }

    public var peopleAtStart = 1
    public var peopleRows: [PeopleRow] = []
    public var airRows: [TimeRow] = []
    public var airCleanerRunning = false
    /// What the person answered about a fall of the CO2. Kept apart from the rows, which stay ordinary rows.
    public internal(set) var fallQuestion: CO2SessionAir.FallQuestion?
    /// The row that answer made, while it's still there.
    var fallRowID: UUID?

    public init() {}

    /// What was saved, or a new form with the changes the room's log already knows.
    public init(saved: CO2SessionAir?, prefilledAirChanges: [Date]) {
        guard let saved, !Self.needsPrefill(saved: saved) else {
            airRows = prefilledAirChanges.map { TimeRow(at: $0) }
            fallQuestion = saved?.fallQuestion
            restoreFallRow()
            return
        }
        peopleAtStart = saved.peopleChanges.first?.people ?? 1
        peopleRows = saved.peopleChanges.dropFirst().map { PeopleRow(at: $0.at, people: $0.people) }
        airRows = saved.airChangedAt.map { TimeRow(at: $0) }
        airCleanerRunning = saved.airCleanerRunning ?? false
        fallQuestion = saved.fallQuestion
        restoreFallRow()
    }

    /// Nothing has gone through Work out yet, whether or not a question was answered: the form starts new.
    public static func needsPrefill(saved: CO2SessionAir?) -> Bool {
        saved?.peopleChanges.isEmpty ?? true
    }

    public func peopleChanges(startedAt: Date) -> [CO2SessionAir.PeopleChange] {
        [.init(at: startedAt, people: peopleAtStart)] + peopleRows.map { .init(at: $0.at, people: $0.people) }
    }

    public func air(startedAt: Date) -> CO2SessionAir {
        CO2SessionAir(peopleChanges: peopleChanges(startedAt: startedAt), airChangedAt: airRows.map(\.at), airCleanerRunning: airCleanerRunning, fallQuestion: fallQuestionAsItStands)
    }

    /// The form no longer says what the saved answer was worked out from. No saved answer, nothing to differ from.
    public func differs(from saved: CO2SessionAir?, startedAt: Date) -> Bool {
        guard let saved, !Self.needsPrefill(saved: saved) else { return false }
        func people(_ changes: [CO2SessionAir.PeopleChange]) -> [CO2SessionAir.PeopleChange] { changes.sorted { $0.at < $1.at } }
        return people(peopleChanges(startedAt: startedAt)) != people(saved.peopleChanges)
            || airRows.map(\.at).sorted() != saved.airChangedAt.sorted()
            || airCleanerRunning != (saved.airCleanerRunning ?? false)
    }
}

/// Window, door, or fan changes the person already told the room's log about.
public enum CO2AirPrefill {
    /// Changes closer together than this are one change of the air.
    public static let joinWithinSeconds: TimeInterval = 6 * 60

    /// The person's real changes inside the reading: a state known before and known after, that differ.
    /// Saying what a door is for the first time is a record, not a change of the air. A corrected entry
    /// counts as its correction says. "People at the start" isn't prefilled: the room's approximate
    /// occupancy isn't the same fact.
    public static func airChanges(log: OpeningStateLog, start: Date, stop: Date) -> [Date] {
        var targets: [OpeningLogTarget] = []
        for target in log.entries.map(\.target) where !targets.contains(target) { targets.append(target) }
        let changes = targets.flatMap { target -> [Date] in
            let entries = log.effectiveEntries(for: target)
            return entries.enumerated().compactMap { index, entry in
                guard entry.source == .user, entry.occurredAt >= start, entry.occurredAt < stop else { return nil }
                let before = index > 0 ? entries[index - 1].newValue : (entry.kind == .change ? entry.oldValue : nil)
                guard let before, let after = entry.newValue, isKnown(before), isKnown(after), before != after else { return nil }
                return entry.occurredAt
            }
        }.sorted()
        var joined: [Date] = []
        var last: Date?
        for change in changes {
            if let last, change.timeIntervalSince(last) <= joinWithinSeconds {
                // The same change of the air: the time it began stays.
            } else {
                joined.append(change)
            }
            last = change
        }
        return joined
    }

    /// The changes that leave enough readings beside them for the fit's number on each side, and enough in
    /// all for every number the fit would then look for, earliest first.
    /// A row put in by itself must not turn a reading that works into a refusal, or give a number from a
    /// few readings. The person can still add one by hand.
    public static func leavingEnoughBeside(_ changes: [Date], minutes: [CO2SessionMinute]) -> [Date] {
        let kept = CO2AirRules.keptReadings(minutes)
        guard let first = kept.first?.time, let last = kept.last?.time else { return [] }
        let hours = last.timeIntervalSince(first) / 3600
        let readingCount = kept.count
        return changes.reduce(into: [Date]()) { kept, change in
            let tried = kept + [change]
            let isInside = CO2AirRules.stretches(minutes: minutes, airChangedAt: tried).count == tried.count + 1
            // The fit's times: its start, its end, and each change between them.
            let isEnough = CO2AirRules.hasEnoughToFit(hours: hours, readings: readingCount, ventilationTimes: tried.count + 2)
            if isInside, isEnough, !CO2AirRules.hasShortStretch(minutes: minutes, airChangedAt: tried) { kept = tried }
        }
    }

    private static func isKnown(_ value: String) -> Bool {
        value != SurfaceOpeningState.unknown.rawValue
    }
}

/// One stretch of the answer, as the screen says it.
public struct CO2AirAnswerLine: Equatable, Sendable {
    public var headline: String
    public var detail: String

    public init(headline: String, detail: String) {
        self.headline = headline
        self.detail = detail
    }
}
