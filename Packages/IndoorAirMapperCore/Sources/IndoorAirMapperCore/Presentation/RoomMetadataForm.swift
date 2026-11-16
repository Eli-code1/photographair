import Foundation

/// The editable room fields of spec §48 to §52, held as text the way a form edits them.
/// Building and floor are not asked (owner decision). `RoomRecord` keeps them so older files
/// load, and `updatedRoom` never touches them, so a value an older room has survives a save.
public struct RoomMetadataFormValues: Equatable, Sendable {
    public var name: String
    public var roomNumber: String
    public var occupancyText: String
    public var activity: String
    public var notes: String
    public var doorState: OpeningState
    public var windowState: OpeningState
    public var hvacOperatingState: HVACOperatingState

    public init(room: RoomRecord) {
        name = room.name
        roomNumber = room.roomNumber ?? ""
        occupancyText = room.approximateOccupancy.map(String.init) ?? ""
        activity = room.activity ?? ""
        notes = room.notes ?? ""
        doorState = room.doorState
        windowState = room.windowState
        hvacOperatingState = room.hvacOperatingState
    }
}

public enum RoomMetadataIssue: Equatable, Sendable {
    case nameRequired
    case occupancyNotAWholeNumber
}

public enum RoomMetadataForm {
    public static func issues(for values: RoomMetadataFormValues) -> [RoomMetadataIssue] {
        var issues: [RoomMetadataIssue] = []
        if trimmed(values.name) == nil { issues.append(.nameRequired) }
        if case .failure = occupancy(from: values.occupancyText) { issues.append(.occupancyNotAWholeNumber) }
        return issues
    }

    /// The room with the form applied, or nil while any issue blocks saving.
    /// Returns `room` unchanged (same `updatedAt`) when nothing differs, so callers can skip the save.
    public static func updatedRoom(_ room: RoomRecord, with values: RoomMetadataFormValues, now: Date) -> RoomRecord? {
        guard let name = trimmed(values.name), case .success(let occupancy) = occupancy(from: values.occupancyText) else {
            return nil
        }
        var updated = room
        updated.name = name
        updated.roomNumber = trimmed(values.roomNumber)
        updated.approximateOccupancy = occupancy
        updated.activity = trimmed(values.activity)
        updated.notes = trimmed(values.notes)
        updated.doorState = values.doorState
        updated.windowState = values.windowState
        updated.hvacOperatingState = values.hvacOperatingState
        if updated != room { updated.updatedAt = now }
        return updated
    }

    public static func message(for issue: RoomMetadataIssue) -> String {
        switch issue {
        case .nameRequired:
            return "Enter a room name. Other changes are saved once the room has a name."
        case .occupancyNotAWholeNumber:
            return "Enter the approximate number of occupants as a whole number, for example 24."
        }
    }

    /// The owner could not tell that "HVAC appears" asked whether the system is running, so each
    /// state is asked as a full question with plain choices.
    public static let hvacQuestion = "Is the heating or air conditioning running right now?"
    public static let doorQuestion = "Are the doors open?"
    public static let windowQuestion = "Are the windows open?"

    /// Running = `.on`, Not running = `.off`, Not sure = `.unknown`. Stored values do not change.
    public static let hvacChoices: [HVACOperatingState] = [.on, .off, .unknown]
    /// Open = `.open`, Partly Open = `.partiallyOpen`, Closed = `.closed`, Not Sure = `.unknown`. Task b102: the
    /// first three are the lab's ontology's labels (OntologyScreenWordsTests).
    public static let openingChoices: [OpeningState] = [.open, .partiallyOpen, .closed, .unknown]

    public static func title(for state: OpeningState) -> String {
        switch state {
        case .open: return "Open"
        case .closed: return "Closed"
        case .partiallyOpen: return "Partly Open"
        case .unknown: return AppWords.notSureChoice
        }
    }

    public static func title(for state: HVACOperatingState) -> String {
        switch state {
        case .on: return "Running"
        case .off: return "Not running"
        case .unknown: return "Not sure"
        }
    }

    private struct NotAWholeNumber: Error {}

    /// Empty text means "not recorded", which is different from zero occupants.
    private static func occupancy(from text: String) -> Result<Int?, NotAWholeNumber> {
        guard let text = trimmed(text) else { return .success(nil) }
        guard let value = Int(text), value >= 0 else { return .failure(NotAWholeNumber()) }
        return .success(value)
    }

    private static func trimmed(_ text: String) -> String? {
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }
}
