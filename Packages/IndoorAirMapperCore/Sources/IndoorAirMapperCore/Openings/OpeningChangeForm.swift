import Foundation

/// Something a change can be recorded for, in what was the room screen's "Add a Change" form. Task 103 removed that
/// form with the History page, so no screen uses this now; it is left for a later cleanup.
public struct OpeningChangeTargetOption: Identifiable, Hashable, Sendable {
    public var target: OpeningLogTarget
    public var name: String
    public var surfaceKind: SurfaceKind?
    /// Raw values, in the order the form offers them.
    public var choices: [String]

    public var id: String { target.surfaceID?.uuidString ?? target.kind.rawValue }
}

/// The room screen's list of changes: what can be recorded, the entries a form makes, and the
/// room-wide answer the room form must show after a correction or an added change.
public enum OpeningChangeForm {
    /// The three room-wide answers first, then every door and window by number.
    public static func targets(openings: RoomOpenings) -> [OpeningChangeTargetOption] {
        let roomWide = RoomMetadataForm.openingChoices.map(\.rawValue)
        var options = [
            OpeningChangeTargetOption(target: .allDoors, name: OpeningStateLog.allDoorsName, surfaceKind: nil, choices: roomWide),
            OpeningChangeTargetOption(target: .allWindows, name: OpeningStateLog.allWindowsName, surfaceKind: nil, choices: roomWide),
            OpeningChangeTargetOption(target: .hvacRunning, name: OpeningStateLog.hvacName, surfaceKind: nil, choices: RoomMetadataForm.hvacChoices.map(\.rawValue)),
        ]
        options += openings.items.map { item in
            OpeningChangeTargetOption(target: .surface(item.id), name: item.name, surfaceKind: item.kind,
                                      choices: SurfaceOpeningState.choices(for: item.kind).map(\.rawValue))
        }
        return options
    }

    /// The choices a correction of `entry` offers: the same as for its target.
    public static func choices(for entry: OpeningStateLogEntry) -> [String] {
        switch entry.target.kind {
        case .allDoors, .allWindows: return RoomMetadataForm.openingChoices.map(\.rawValue)
        case .hvacRunning: return RoomMetadataForm.hvacChoices.map(\.rawValue)
        case .surface: return SurfaceOpeningState.choices(for: entry.surfaceKind ?? .door).map(\.rawValue)
        }
    }

    /// "Open", "Not sure", "Running": the words the room form uses for room-wide answers, the
    /// inspector's words for a door or window.
    public static func title(forValue value: String, target: OpeningLogTarget) -> String {
        switch target.kind {
        case .hvacRunning:
            return HVACOperatingState(rawValue: value).map(RoomMetadataForm.title(for:)) ?? value
        case .allDoors, .allWindows:
            return OpeningState(rawValue: value).map(RoomMetadataForm.title(for:)) ?? value
        case .surface:
            return SurfaceOpeningState(rawValue: value).map(OpeningStateText.title) ?? value
        }
    }

    /// A change the user adds, possibly for a time in the past ("the door was opened at about 8:30").
    /// A time in the future is moved to now. The old value is what the log said just before that time.
    public static func change(option: OpeningChangeTargetOption, value: String, occurredAt: Date, note: String?, log: OpeningStateLog, now: Date) -> OpeningStateLogEntry {
        let time = min(occurredAt, now)
        return .change(
            target: option.target, targetName: option.name, surfaceKind: option.surfaceKind,
            from: log.entry(for: option.target, before: time)?.newValue, to: value,
            occurredAt: time, recordedAt: now, source: .user, note: note
        )
    }

    /// The value the room form should show for a room-wide answer, when the log's current entry for
    /// it differs from `room`. Nil when they agree or the target is not room-wide.
    public static func roomWideValueToApply(log: OpeningStateLog, target: OpeningLogTarget, room: RoomRecord) -> String? {
        let recorded: String
        switch target.kind {
        case .allDoors: recorded = room.doorState.rawValue
        case .allWindows: recorded = room.windowState.rawValue
        case .hvacRunning: recorded = room.hvacOperatingState.rawValue
        case .surface: return nil
        }
        guard let current = log.currentEntry(for: target)?.newValue, current != recorded else { return nil }
        return current
    }
}

public extension OpeningChangeForm {
    /// Doors (or windows) with their own answer that differs from a new room answer. These are the
    /// ones the room screen asks about. A window marked "does not open" is never asked about.
    static func ownAnswersDiffering(from roomAnswer: OpeningState, kind: SurfaceKind, openings: RoomOpenings) -> [RoomOpeningItem] {
        let value = SurfaceOpeningState(roomAnswer)
        return openings.items.filter {
            $0.kind == kind && $0.resolved.basis == .own && $0.resolved.state != value && $0.resolved.state != .doesNotOpen
        }
    }

    /// "All doors": one change per door, from its own answer to the room answer.
    static func changesForAll(_ items: [RoomOpeningItem], to roomAnswer: OpeningState, at date: Date) -> [OpeningStateLogEntry] {
        let value = SurfaceOpeningState(roomAnswer)
        return items.map { item in
            .change(target: .surface(item.id), targetName: item.name, surfaceKind: item.kind, from: item.resolved.state.rawValue,
                    to: value.rawValue, occurredAt: date, recordedAt: date, source: .user)
        }
    }
}

public extension OpeningStateEditor {
    /// Logs the room form's changed answers, computed from the stored log inside the editor's
    /// gate, so two quick saves never log the same change twice.
    @discardableResult
    func recordRoomWideChanges(from previous: RoomRecord, to updated: RoomRecord, at date: Date) async throws -> [OpeningStateLogEntry] {
        try await record(making: { $0.roomWideChanges(from: previous, to: updated, at: date) })
    }

    /// After a scan: the doors' scanned values, and the room door answer when the scan set it.
    @discardableResult
    func recordScan(geometry: RoomGeometry, names: [UUID: String], previous: RoomRecord, updated: RoomRecord, at date: Date) async throws -> [OpeningStateLogEntry] {
        try await record(making: { log in
            var entries = log.scanEntries(geometry: geometry, names: names, recordedAt: date)
            if previous.doorState != updated.doorState {
                entries += log.roomWideChanges(from: previous, to: updated, at: geometry.capturedAt).map { entry in
                    var fromScan = entry
                    fromScan.source = .scan
                    fromScan.recordedAt = date
                    return fromScan
                }.filter { $0.target == .allDoors }
            }
            return entries
        })
    }
}

public extension RoomMetadataFormValues {
    /// Shows a room-wide value from the change log in the room form. A value that does not fit is ignored.
    mutating func apply(roomWideValue value: String, for target: OpeningLogTarget) {
        switch target.kind {
        case .allDoors: doorState = OpeningState(rawValue: value) ?? doorState
        case .allWindows: windowState = OpeningState(rawValue: value) ?? windowState
        case .hvacRunning: hvacOperatingState = HVACOperatingState(rawValue: value) ?? hvacOperatingState
        case .surface: break
        }
    }
}
