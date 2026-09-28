import Foundation

/// Entries the app adds on its own: the room form's answers when they change, and the scan's
/// starting values of the doors.
public extension OpeningStateLog {
    static let allDoorsName = "All doors"
    static let allWindowsName = "All windows"
    static let hvacName = "Heating or air conditioning"

    /// One entry per room-wide answer that differs between the two records. The old value is the
    /// last logged value when there is one, otherwise the previous record's, so a room saved before
    /// the log existed still records where it came from. A value the log already has is not repeated,
    /// which also keeps a correction made in the list from being logged a second time by the form.
    func roomWideChanges(from previous: RoomRecord, to updated: RoomRecord, at date: Date) -> [OpeningStateLogEntry] {
        let answers: [(OpeningLogTarget, String, String, String)] = [
            (.allDoors, Self.allDoorsName, previous.doorState.rawValue, updated.doorState.rawValue),
            (.allWindows, Self.allWindowsName, previous.windowState.rawValue, updated.windowState.rawValue),
            (.hvacRunning, Self.hvacName, previous.hvacOperatingState.rawValue, updated.hvacOperatingState.rawValue),
        ]
        return answers.compactMap { target, name, before, after in
            let old = currentEntry(for: target)?.newValue ?? before
            guard old != after else { return nil }
            return .change(target: target, targetName: name, surfaceKind: nil, from: old, to: after, occurredAt: date, recordedAt: date, source: .user)
        }
    }

    /// The scan's open or closed value of every door that has one and no entry yet, dated when the
    /// room was captured. Doors a person already set, and windows (the scan has no window state), get none.
    func scanEntries(geometry: RoomGeometry, names: [UUID: String], recordedAt: Date) -> [OpeningStateLogEntry] {
        geometry.surfaces.compactMap { surface in
            guard surface.kind == .door, let isOpen = surface.doorIsOpen,
                  !entries.contains(where: { $0.target == .surface(surface.id) }) else { return nil }
            let state: SurfaceOpeningState = isOpen ? .open : .closed
            return .change(
                target: .surface(surface.id), targetName: names[surface.id] ?? "Door", surfaceKind: .door, from: nil, to: state.rawValue,
                occurredAt: geometry.capturedAt, recordedAt: recordedAt, source: .scan
            )
        }
    }
}
