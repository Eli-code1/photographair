import Foundation
import Observation
import IndoorAirMapperCore

/// Task 30: the room screen's list of changes of door, window, and heating states. Entries are
/// only ever added: a change, possibly for a time in the past, a note on an entry, or a
/// correction of a wrong entry. Nothing is deleted.
@MainActor @Observable final class RoomChangesModel {
    private(set) var log: OpeningStateLog
    private(set) var targets: [OpeningChangeTargetOption] = []
    /// The doors and windows of the room model now; entries of others are from an earlier scan.
    private(set) var currentSurfaceIDs: Set<UUID>?
    var errorMessage: String?
    /// Design batch E (review D, N1): the alert's title says what failed.
    var errorTitle = AlertTitles.changeNotSaved

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let editor: OpeningStateEditor?
    @ObservationIgnored private let projectID: UUID
    @ObservationIgnored private let roomID: UUID
    /// Called when the log's current value of a room-wide answer differs from the room form, after
    /// a correction or an added change, so the form shows (and saves) what the log now says.
    @ObservationIgnored var onRoomWideValue: ((OpeningLogTarget, String) -> Void)?

    init(store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
        log = OpeningStateLog(roomID: roomID)
        editor = OpeningStateLogStorage.logStore(for: store).map { OpeningStateEditor(store: $0, projectID: projectID, roomID: roomID) }
    }

    var canAdd: Bool { editor != nil }

    func rows(now: Date) -> [OpeningChangeRow] {
        OpeningStateText.rows(for: log, now: now, currentSurfaceIDs: currentSurfaceIDs)
    }

    func entry(_ id: UUID) -> OpeningStateLogEntry? {
        log.entries.first { $0.id == id }
    }

    func load() async {
        guard let editor else { return }
        do {
            log = try await editor.load()
            let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
            let annotations = (try? await store.loadAnnotations(projectID: projectID, roomID: roomID)) ?? RoomAnnotations(roomID: roomID)
            let room = try? await store.loadRoom(projectID: projectID, roomID: roomID)
            targets = OpeningChangeForm.targets(openings: RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: log))
            currentSurfaceIDs = geometry.map { Set($0.surfaces.map(\.id)) }
        } catch {
            AppLog.persistence.error("opening-states.json could not be read: \(error.localizedDescription, privacy: .public)")
            errorTitle = AlertTitles.changesNotLoaded
            errorMessage = "The list of changes could not be read: \(error.localizedDescription)"
        }
    }

    /// Doors (or windows) with their own answer that a new room answer would differ from, freshly read.
    func ownAnswersDiffering(from roomAnswer: OpeningState, kind: SurfaceKind) async -> [RoomOpeningItem] {
        guard let editor, let log = try? await editor.load() else { return [] }
        let geometry = try? await store.loadGeometry(projectID: projectID, roomID: roomID)
        let annotations = (try? await store.loadAnnotations(projectID: projectID, roomID: roomID)) ?? RoomAnnotations(roomID: roomID)
        let room = try? await store.loadRoom(projectID: projectID, roomID: roomID)
        let openings = RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: log)
        return OpeningChangeForm.ownAnswersDiffering(from: roomAnswer, kind: kind, openings: openings)
    }

    /// "All doors": each of them gets its own change entry to the room answer.
    func applyRoomAnswer(_ roomAnswer: OpeningState, to items: [RoomOpeningItem]) async {
        let entries = OpeningChangeForm.changesForAll(items, to: roomAnswer, at: Date())
        _ = await append { _ in entries }
    }

    func addChange(option: OpeningChangeTargetOption, value: String, occurredAt: Date, note: String) async -> Bool {
        await append { log in [OpeningChangeForm.change(option: option, value: value, occurredAt: occurredAt, note: note, log: log, now: Date())] }
    }

    func addNote(to entry: OpeningStateLogEntry, text: String) async -> Bool {
        await append { _ in [try OpeningStateLogEntry.note(on: entry, text: text, recordedAt: Date())] }
    }

    func correct(_ entry: OpeningStateLogEntry, to value: String, note: String) async -> Bool {
        await append { _ in [try OpeningStateLogEntry.correction(of: entry, to: value, recordedAt: Date(), note: note)] }
    }

    private func append(_ make: @escaping @Sendable (OpeningStateLog) throws -> [OpeningStateLogEntry]) async -> Bool {
        guard let editor else { return false }
        do {
            let added = try await editor.record(making: make)
            log = await editor.current
            if let room = try? await store.loadRoom(projectID: projectID, roomID: roomID) {
                for target in Set(added.map(\.target)) {
                    if let value = OpeningChangeForm.roomWideValueToApply(log: log, target: target, room: room) {
                        onRoomWideValue?(target, value)
                    }
                }
            }
            return true
        } catch {
            AppLog.persistence.error("Change not added: \(error.localizedDescription, privacy: .public)")
            errorTitle = AlertTitles.changeNotSaved
            errorMessage = "The change couldn't be saved: \(error.localizedDescription) Try again (the list is still as it was)."
            return false
        }
    }
}

/// Task 30: logs the room form's changed answers after the room was saved.
enum RoomChangesRecorder {
    /// Returns true when something was logged. A failure is logged and shown nowhere else: the room
    /// itself is saved, and the next change of the answer logs the change from the logged value.
    static func recordRoomWideChanges(store: any ProjectStoring, projectID: UUID, previous: RoomRecord, updated: RoomRecord) async -> Bool {
        guard let logStore = OpeningStateLogStorage.logStore(for: store),
              previous.doorState != updated.doorState || previous.windowState != updated.windowState
                || previous.hvacOperatingState != updated.hvacOperatingState else { return false }
        let editor = OpeningStateEditor(store: logStore, projectID: projectID, roomID: updated.id)
        do {
            return try await !editor.recordRoomWideChanges(from: previous, to: updated, at: Date()).isEmpty
        } catch {
            AppLog.persistence.error("Room answer change not logged: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
