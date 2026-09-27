import Foundation

/// The editable room fields of spec §48 to §52, held as text the way a form edits them.
public struct RoomMetadataFormValues: Equatable, Sendable {
    public var name: String
    public var roomNumber: String
    public var building: String
    public var floor: String
    public var occupancyText: String
    public var activity: String
    public var notes: String
    public var doorState: OpeningState
    public var windowState: OpeningState
    public var hvacOperatingState: HVACOperatingState

    public init(room: RoomRecord) {
        name = room.name
        roomNumber = room.roomNumber ?? ""
        building = room.building ?? ""
        floor = room.floor ?? ""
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
        updated.building = trimmed(values.building)
        updated.floor = trimmed(values.floor)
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

    public static func title(for state: OpeningState) -> String {
        switch state {
        case .open: return "Open"
        case .closed: return "Closed"
        case .partiallyOpen: return "Partially open"
        case .unknown: return "Unknown"
        }
    }

    public static func title(for state: HVACOperatingState) -> String {
        switch state {
        case .on: return "On"
        case .off: return "Off"
        case .unknown: return "Unknown"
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
