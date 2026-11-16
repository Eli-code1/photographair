import Foundation

/// One row of the room screen's "Changes" list.
public struct OpeningChangeRow: Identifiable, Equatable, Sendable {
    public var id: UUID
    /// "Today 9:14 PM: Door 2 opened"
    public var text: String
    /// The entry's own note first, then notes added later.
    public var notes: [String]
    public var isCorrected: Bool
    /// "Corrected by a later entry", "Added afterwards", or nil.
    public var detail: String?
}

/// Plain words for states and changes. No domain logic lives in the views.
public enum OpeningStateText {
    /// Explains the marks of the drawing, under the list of doors and windows.
    public static let legend = "In the drawing, an open door is swung wide and a partly open door a little. "
        + "A closed door sits flat in its doorway. An open window has its pane tilted in at the top, a partly open one a little. "
        + "A closed window, or one that doesn't open, has its pane flat in the wall. "
        + "Each one carries its name, and one nobody has answered for yet is drawn closed. The hinge side and the swing are a guess."

    public static let partlyOpenAirflowNote = "Partly open doors and windows are drawn as open in this estimate."

    public struct RoomAnswerQuestion: Equatable, Sendable {
        public var title: String
        public var message: String
        public var allButton: String
        public var othersButton: String
    }

    /// Asked when the room answer for all doors (or windows) changes while some have their own answer.
    public static func roomAnswerQuestion(kind: SurfaceKind, names: [String]) -> RoomAnswerQuestion {
        let plural = kind == .window ? "windows" : "doors"
        let list: String
        switch names.count {
        case 0, 1: list = names.first ?? ""
        case 2: list = "\(names[0]) and \(names[1])"
        default: list = names.dropLast().joined(separator: ", ") + ", and " + (names.last ?? "")
        }
        let message = names.count == 1
            ? "\(list) was set on its own. Change it too, or only the other \(plural)?"
            : "\(list) were set one by one. Change them too, or only the other \(plural)?"
        return RoomAnswerQuestion(title: "Some \(plural) have their own answer", message: message, allButton: "All \(plural.capitalized)", othersButton
: "Only the Others")
    }

    /// Task b102: the lab's ontology's labels, except Not known (OntologyScreenWordsTests).
    public static func title(_ state: SurfaceOpeningState) -> String {
        switch state {
        case .open: return "Open"
        case .partiallyOpen: return "Partly Open"
        case .closed: return "Closed"
        case .doesNotOpen: return "Does Not Open"
        case .unknown: return "Not known"
        }
    }

    public static func basisNote(_ basis: OpeningStateBasis, kind: SurfaceKind) -> String {
        switch basis {
        case .own: return "Set for this \(kind == .window ? "window" : "door")."
        case .roomWide: return "From the room's answer for all \(kind == .window ? "windows" : "doors")."
        case .scan: return "From the room scan."
        case .none: return "Nobody has said yet."
        }
    }

    /// "Door 2 opened", "All windows closed", "Heating or air conditioning turned on".
    public static func sentence(for entry: OpeningStateLogEntry) -> String {
        let value = entry.newValue ?? ""
        let verb: String
        if entry.target.kind == .hvacRunning {
            switch HVACOperatingState(rawValue: value) {
            case .on: verb = "turned on"
            case .off: verb = "turned off"
            case .unknown, nil: verb = "set to not sure"
            }
        } else {
            switch SurfaceOpeningState(rawValue: value) {
            case .open: verb = "opened"
            case .partiallyOpen: verb = "partly opened"
            case .closed: verb = "closed"
            case .doesNotOpen: verb = "marked as does not open"
            case .unknown, nil: verb = "set to not known"
            }
        }
        let prefix = entry.kind == .correction ? "Correction: " : ""
        let suffix = entry.source == .scan ? ", from the scan" : ""
        return "\(prefix)\(entry.targetName) \(verb)\(suffix)"
    }

    /// "Today 9:14 PM", "Yesterday 9:14 PM", "Sep 24 9:14 PM".
    public static func time(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let clock = DateFormatter()
        clock.locale = locale
        clock.timeZone = calendar.timeZone
        clock.dateFormat = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: locale) ?? "h:mm a"
        let day: String
        if calendar.isDate(date, inSameDayAs: now) {
            day = "Today"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            day = "Yesterday"
        } else {
            let dayFormatter = DateFormatter()
            dayFormatter.locale = locale
            dayFormatter.timeZone = calendar.timeZone
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            dayFormatter.dateFormat = DateFormatter.dateFormat(fromTemplate: sameYear ? "MMMd" : "yMMMd", options: 0, locale: locale) ?? "MMM d"
            day = dayFormatter.string(from: date)
        }
        // Recent formatters put a narrow no-break space before "PM"; plain spaces keep the list and the export alike.
        let text = "\(day) \(clock.string(from: date))"
        return text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    private static func named(_ entry: OpeningStateLogEntry, _ current: Set<UUID>?) -> OpeningStateLogEntry {
        guard let current, let id = entry.target.surfaceID, !current.contains(id) else { return entry }
        var renamed = entry
        renamed.targetName += " (from an earlier scan)"
        return renamed
    }

    /// Every change and correction, newest first by when it happened. Notes are shown under the entry they belong to.
    /// `currentSurfaceIDs`: the doors and windows of the room model now. An entry of a surface that is not
    /// among them is named "Door 1 (from an earlier scan)". Nil names every entry as recorded.
    public static func rows(for log: OpeningStateLog, now: Date, calendar: Calendar = .current, locale: Locale = .current,
                            currentSurfaceIDs: Set<UUID>? = nil) -> [OpeningChangeRow] {
        log.entries.enumerated()
            .filter { $0.element.setsState }
            .sorted { ($0.element.occurredAt, $0.offset) > ($1.element.occurredAt, $1.offset) }
            .map { _, entry in
                let corrected = log.isCorrected(entry.id)
                let addedLater = entry.recordedAt.timeIntervalSince(entry.occurredAt) > 60 && entry.kind == .change
                return OpeningChangeRow(
                    id: entry.id,
                    text: "\(time(entry.occurredAt, now: now, calendar: calendar, locale: locale)): \(sentence(for: named(entry, currentSurfaceIDs)))",
                    notes: ([entry.note] + log.notes(for: entry.id).map(\.note)).compactMap { $0 },
                    isCorrected: corrected,
                    detail: corrected ? "Corrected by a later entry" : (addedLater ? "Added afterwards" : nil)
                )
            }
    }
}
