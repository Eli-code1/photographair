import Foundation

public enum OpeningLogTargetKind: String, Codable, Sendable, CaseIterable {
    case surface, allDoors, allWindows, hvacRunning
}

/// What a log entry is about: one door or window, or one of the room-wide answers of the room form.
/// A plain struct rather than an enum with a payload, so the JSON reads as two simple fields.
public struct OpeningLogTarget: Codable, Hashable, Sendable {
    public var kind: OpeningLogTargetKind
    /// Only for `.surface`: the id of the door or window in room-geometry.json.
    public var surfaceID: UUID?

    public init(kind: OpeningLogTargetKind, surfaceID: UUID? = nil) {
        self.kind = kind
        self.surfaceID = kind == .surface ? surfaceID : nil
    }

    public static func surface(_ id: UUID) -> OpeningLogTarget { OpeningLogTarget(kind: .surface, surfaceID: id) }
    public static let allDoors = OpeningLogTarget(kind: .allDoors)
    public static let allWindows = OpeningLogTarget(kind: .allWindows)
    public static let hvacRunning = OpeningLogTarget(kind: .hvacRunning)
}

/// How a state was set.
public enum OpeningChangeSource: String, Codable, Sendable, CaseIterable {
    /// By the user in the app.
    case user
    /// From the room scan (RoomPlan's open or closed door).
    case scan
}

public enum OpeningLogEntryKind: String, Codable, Sendable, CaseIterable {
    /// A new state.
    case change
    /// Replaces the state of an earlier, wrong entry. The wrong entry stays in the log.
    case correction
    /// Adds a note to an earlier entry without changing any state.
    case note
}

public enum OpeningStateLogError: Error, Equatable, LocalizedError {
    case duplicateEntry
    case valueDoesNotFitTarget
    case referencedEntryMissing
    case emptyNote
    case entriesWouldBeLost

    public var errorDescription: String? {
        switch self {
        case .duplicateEntry: return "This change is already in the list."
        case .valueDoesNotFitTarget: return "This state does not fit a door, a window, or the heating question."
        case .referencedEntryMissing: return "The entry this refers to is not in the list of changes."
        case .emptyNote: return "Enter a note first."
        case .entriesWouldBeLost: return "The list of changes on the iPad has entries this copy does not have, so it was not replaced."
        }
    }
}

/// One entry of a room's change log. Entries are never edited or removed.
public struct OpeningStateLogEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: OpeningLogEntryKind
    public var target: OpeningLogTarget
    /// The name when the entry was made ("Door 2", "All doors"), so the entry stays readable after
    /// a rename or a new scan with new surface ids.
    public var targetName: String
    /// Door or window for `.surface` targets, nil otherwise.
    public var surfaceKind: SurfaceKind?
    /// Raw value of `SurfaceOpeningState` (doors, windows, all doors, all windows) or of
    /// `HVACOperatingState` (heating question). Nil when the earlier value was never recorded, and for notes.
    public var oldValue: String?
    public var newValue: String?
    /// When the change happened. Earlier than `recordedAt` for a change added afterwards.
    public var occurredAt: Date
    /// When the entry was added to the log.
    public var recordedAt: Date
    public var source: OpeningChangeSource
    /// The entry a correction or note refers to.
    public var refersToEntryID: UUID?
    /// Never logged (spec §90).
    public var note: String?

    public init(
        id: UUID = UUID(), kind: OpeningLogEntryKind, target: OpeningLogTarget, targetName: String, surfaceKind: SurfaceKind?,
        oldValue: String?, newValue: String?, occurredAt: Date, recordedAt: Date, source: OpeningChangeSource,
        refersToEntryID: UUID? = nil, note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.target = target
        self.targetName = targetName
        self.surfaceKind = surfaceKind
        self.oldValue = oldValue
        self.newValue = newValue
        self.occurredAt = occurredAt
        self.recordedAt = recordedAt
        self.source = source
        self.refersToEntryID = refersToEntryID
        self.note = note
    }

    public static func change(
        target: OpeningLogTarget, targetName: String, surfaceKind: SurfaceKind?, from oldValue: String?, to newValue: String,
        occurredAt: Date, recordedAt: Date, source: OpeningChangeSource, note: String? = nil
    ) -> OpeningStateLogEntry {
        OpeningStateLogEntry(
            kind: .change, target: target, targetName: targetName, surfaceKind: surfaceKind, oldValue: oldValue, newValue: newValue,
            occurredAt: occurredAt, recordedAt: recordedAt, source: source, note: cleanNote(note)
        )
    }

    /// Says what was really true at the wrong entry's time (or at `occurredAt` when given).
    /// The old value is the wrong entry's new value, which is what the correction replaces.
    public static func correction(of wrong: OpeningStateLogEntry, to newValue: String, recordedAt: Date, note: String?, occurredAt: Date? = nil) throws -> OpeningStateLogEntry {
        guard wrong.kind != .note else { throw OpeningStateLogError.referencedEntryMissing }
        return OpeningStateLogEntry(
            kind: .correction, target: wrong.target, targetName: wrong.targetName, surfaceKind: wrong.surfaceKind,
            oldValue: wrong.newValue, newValue: newValue, occurredAt: occurredAt ?? wrong.occurredAt, recordedAt: recordedAt,
            source: .user, refersToEntryID: wrong.id, note: cleanNote(note)
        )
    }

    public static func note(on entry: OpeningStateLogEntry, text: String, recordedAt: Date) throws -> OpeningStateLogEntry {
        guard let note = cleanNote(text) else { throw OpeningStateLogError.emptyNote }
        return OpeningStateLogEntry(
            kind: .note, target: entry.target, targetName: entry.targetName, surfaceKind: entry.surfaceKind,
            oldValue: nil, newValue: nil, occurredAt: entry.occurredAt, recordedAt: recordedAt, source: .user,
            refersToEntryID: entry.id, note: note
        )
    }

    static func cleanNote(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Changes and corrections set a state; notes do not.
    var setsState: Bool { kind != .note }
}

/// Root of opening-states.json: every change of a door's, a window's, or a room-wide answer's
/// state, oldest recorded first. Append only: the only way to change it is `appending`.
public struct OpeningStateLog: Codable, Equatable, Sendable {
    public static let fileName = "opening-states.json"

    public var schemaVersion: Int
    public var roomID: UUID
    public var entries: [OpeningStateLogEntry]

    public init(schemaVersion: Int = SchemaVersion.current, roomID: UUID, entries: [OpeningStateLogEntry] = []) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.entries = entries
    }

    /// The log with `entry` at the end. Refuses an entry already in the log, a value that does not
    /// fit its target, and a correction or note that refers to an entry not in the log.
    public func appending(_ entry: OpeningStateLogEntry) throws -> OpeningStateLog {
        guard !entries.contains(where: { $0.id == entry.id }) else { throw OpeningStateLogError.duplicateEntry }
        if entry.kind != .change {
            guard let referenced = entry.refersToEntryID, let original = entries.first(where: { $0.id == referenced }),
                  original.target == entry.target, original.kind != .note else {
                throw OpeningStateLogError.referencedEntryMissing
            }
        }
        if entry.kind == .note {
            guard entry.note != nil else { throw OpeningStateLogError.emptyNote }
        } else {
            guard let value = entry.newValue, Self.fits(value, target: entry.target, surfaceKind: entry.surfaceKind),
                  entry.oldValue.map({ Self.fits($0, target: entry.target, surfaceKind: entry.surfaceKind) }) ?? true else {
                throw OpeningStateLogError.valueDoesNotFitTarget
            }
        }
        var copy = self
        copy.entries.append(entry)
        return copy
    }

    /// True when this log keeps every entry of `stored` unchanged and in order, with any new ones after.
    public func isAppendOnlyExtension(of stored: OpeningStateLog) -> Bool {
        roomID == stored.roomID && entries.count >= stored.entries.count && Array(entries.prefix(stored.entries.count)) == stored.entries
    }

    public func isCorrected(_ entryID: UUID) -> Bool {
        entries.contains { $0.kind == .correction && $0.refersToEntryID == entryID }
    }

    /// Notes added to an entry afterwards, oldest first. The entry's own note is not among them.
    public func notes(for entryID: UUID) -> [OpeningStateLogEntry] {
        entries.filter { $0.kind == .note && $0.refersToEntryID == entryID }
    }

    /// The entries that set the state of `target` and were not corrected later, in the order the
    /// changes happened. A change added afterwards with an earlier time sorts by that time.
    public func effectiveEntries(for target: OpeningLogTarget) -> [OpeningStateLogEntry] {
        entries.enumerated()
            .filter { $0.element.target == target && $0.element.setsState && !isCorrected($0.element.id) }
            .sorted { ($0.element.occurredAt, $0.offset) < ($1.element.occurredAt, $1.offset) }
            .map(\.element)
    }

    /// The current state of `target` is the last effective entry.
    public func currentEntry(for target: OpeningLogTarget) -> OpeningStateLogEntry? {
        effectiveEntries(for: target).last
    }

    /// The last effective entry of any of `targets`, for a door whose earlier scan had another id.
    public func currentEntry(forAny targets: [OpeningLogTarget]) -> OpeningStateLogEntry? {
        targets.compactMap { target in effectiveEntries(for: target).last.map { (target, $0) } }
            .max { a, b in
                (a.1.occurredAt, entries.firstIndex(of: a.1) ?? 0) < (b.1.occurredAt, entries.firstIndex(of: b.1) ?? 0)
            }?.1
    }

    /// Surface ids with entries that are not in `geometry`: doors and windows of an earlier scan.
    /// Each with the kind and the last name it was recorded under.
    public func goneSurfaces(notIn surfaceIDs: Set<UUID>) -> [(id: UUID, kind: SurfaceKind?, name: String)] {
        var seen: [UUID: (kind: SurfaceKind?, name: String)] = [:]
        var order: [UUID] = []
        for entry in entries {
            guard let id = entry.target.surfaceID, !surfaceIDs.contains(id) else { continue }
            if seen[id] == nil { order.append(id) }
            seen[id] = (entry.surfaceKind, entry.targetName)
        }
        return order.compactMap { id in seen[id].map { (id, $0.kind, $0.name) } }
    }

    /// The last effective entry for `target` that happened at or before `date`, for the old value of a change added afterwards.
    public func entry(for target: OpeningLogTarget, before date: Date) -> OpeningStateLogEntry? {
        effectiveEntries(for: target).last { $0.occurredAt <= date }
    }

    static func fits(_ value: String, target: OpeningLogTarget, surfaceKind: SurfaceKind?) -> Bool {
        switch target.kind {
        case .hvacRunning:
            return HVACOperatingState(rawValue: value) != nil
        case .allDoors, .allWindows:
            return OpeningState(rawValue: value) != nil
        case .surface:
            guard target.surfaceID != nil, let state = SurfaceOpeningState(rawValue: value) else { return false }
            return SurfaceOpeningState.isAllowed(state, for: surfaceKind)
        }
    }
}
