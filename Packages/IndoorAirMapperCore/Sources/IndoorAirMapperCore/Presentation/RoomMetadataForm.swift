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

    /// Task b110 (task b109's review): the room with only the fields the person edited since `baseline` (the form as it
    /// was loaded or last saved), so a field another screen changed meanwhile keeps its newer value. Audit H10: a field
    /// with an issue (no name, an occupancy that isn't a whole number) keeps its stored value and holds back nothing
    /// else. `room` unchanged (same `updatedAt`) when nothing differs. Never nil since audit H10; optional for callers.
    public static func applyingEdits(from baseline: RoomMetadataFormValues, to values: RoomMetadataFormValues, on room: RoomRecord, now: Date) -> RoomRecord? {
        var updated = room
        if values.name != baseline.name, let name = trimmed(values.name) { updated.name = name }
        if values.roomNumber != baseline.roomNumber { updated.roomNumber = trimmed(values.roomNumber) }
        if values.occupancyText != baseline.occupancyText, case .success(let occupancy) = occupancy(from: values.occupancyText) {
            updated.approximateOccupancy = occupancy
        }
        if values.activity != baseline.activity { updated.activity = trimmed(values.activity) }
        if values.notes != baseline.notes { updated.notes = trimmed(values.notes) }
        if values.doorState != baseline.doorState { updated.doorState = values.doorState }
        if values.windowState != baseline.windowState { updated.windowState = values.windowState }
        if values.hvacOperatingState != baseline.hvacOperatingState { updated.hvacOperatingState = values.hvacOperatingState }
        if updated != room { updated.updatedAt = now }
        return updated
    }

    /// Review of task 92, M2: what a save of `values` over `baseline` wrote, as form values: a field with an issue
    /// keeps the baseline's text, so the form stays unsaved there and a reload doesn't replace what was typed.
    public static func savedValues(from baseline: RoomMetadataFormValues, to values: RoomMetadataFormValues) -> RoomMetadataFormValues {
        var saved = values
        if trimmed(values.name) == nil { saved.name = baseline.name }
        if case .failure = occupancy(from: values.occupancyText) { saved.occupancyText = baseline.occupancyText }
        return saved
    }

    /// Audit H10: the form has an edit since `baseline` that can be saved; an edit whose field has an issue can't.
    public static func hasSavableEdits(from baseline: RoomMetadataFormValues, to values: RoomMetadataFormValues) -> Bool {
        var savable = values
        if trimmed(values.name) == nil { savable.name = baseline.name }
        if case .failure = occupancy(from: values.occupancyText) { savable.occupancyText = baseline.occupancyText }
        return savable != baseline
    }

    public static func message(for issue: RoomMetadataIssue) -> String {
        switch issue {
        case .nameRequired:
            return "Enter a room name. Until then the room keeps the name it had."
        case .occupancyNotAWholeNumber:
            return "Enter the approximate number of occupants as a whole number, for example 24."
        }
    }

    /// The owner could not tell that "HVAC appears" asked whether the system is running, so each
    /// state is asked as a full question with plain choices.
    public static let hvacQuestion = "Is the heating or air conditioning running right now?"
    public static let doorQuestion = "Are the doors open?"
    public static let windowQuestion = "Are the windows open?"

    /// Running = `.on`, Not Running = `.off`, Not Sure = `.unknown`. Stored values do not change.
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
        case .off: return "Not Running"
        case .unknown: return "Not Sure"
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

/// Task b110 (task b109's review): the room form's save in one step of the store (`ProjectStoring.updateRoom`), so a
/// location or a scan saved in the same moment is never undone.
public enum RoomMetadataSaving {
    /// Nil when nothing was edited that can be saved (the store isn't touched then). Audit H10: a field with an issue
    /// keeps its stored value and the other edits are saved. Otherwise the record before and after; nothing is written
    /// when nothing changed. Throws when the room is gone (it is never made again) or can't be written.
    public static func save(_ values: RoomMetadataFormValues, baseline: RoomMetadataFormValues, store: any ProjectStoring,
                            projectID: UUID, roomID: UUID, now: Date) async throws -> RoomRecordUpdate? {
        // Fix round 1 (review M2): a form back at its saved values doesn't touch the store, so its wrapper can't mark the
        // room as recorded while sending was off.
        guard RoomMetadataForm.hasSavableEdits(from: baseline, to: values) else { return nil }
        return try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            if let updated = RoomMetadataForm.applyingEdits(from: baseline, to: values, on: room, now: now) { room = updated }
        }
    }
}

/// Keeps the typing delay separate from disk writes. An edit made during a write must wait for
/// that write's baseline, even if the edit restores an older value.
@MainActor
public final class RoomMetadataSaveQueue {
    public typealias Write = @MainActor (RoomMetadataFormValues, RoomMetadataFormValues) async -> Bool

    private struct PendingWrite {
        let values: RoomMetadataFormValues
        let task: Task<Void, Never>
    }

    private var baseline: RoomMetadataFormValues?
    private var delayed: Task<Void, Never>?
    private var pending: PendingWrite?
    public private(set) var revision = 0

    public init() {}

    /// Accept fresh fields from disk only when the form is clean and the read did not overlap a write.
    public func acceptReload(_ loaded: RoomMetadataFormValues, showing current: RoomMetadataFormValues?, startingAt revision: Int) -> Bool {
        guard current == baseline, pending == nil, revision == self.revision else { return false }
        baseline = loaded
        return true
    }

    public func schedule(_ values: RoomMetadataFormValues, after delay: Duration, write: @escaping Write) {
        delayed?.cancel()
        delayed = nil
        guard values != (pending?.values ?? baseline) else { return }
        delayed = Task {
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            delayed = nil
            enqueue(values, write: write)
        }
    }

    /// Capture the form immediately, including edits whose SwiftUI change callback has yet to run.
    @discardableResult
    public func flush(_ values: RoomMetadataFormValues?, write: @escaping Write) -> Task<Void, Never>? {
        delayed?.cancel()
        delayed = nil
        guard let values else { return pending?.task }
        return enqueue(values, write: write)
    }

    @discardableResult
    private func enqueue(_ values: RoomMetadataFormValues, write: @escaping Write) -> Task<Void, Never>? {
        let earlier = pending
        guard values != (earlier?.values ?? baseline), baseline != nil else { return earlier?.task }
        revision += 1
        let thisRevision = revision
        let task = Task {
            await earlier?.task.value
            if let baseline, baseline != values, await write(values, baseline) {
                // Review of task 92, M2: what was saved, so a field with an issue stays unsaved and keeps its text.
                self.baseline = RoomMetadataForm.savedValues(from: baseline, to: values)
            }
            if revision == thisRevision { pending = nil }
        }
        pending = PendingWrite(values: values, task: task)
        return task
    }
}
