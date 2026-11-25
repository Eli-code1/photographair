import Foundation
import Observation
import IndoorAirMapperCore

/// Task 30: the room screen's answers for all doors or all windows, applied to the doors and windows with their own
/// answer when the user says so. Entries are only ever added; nothing is deleted. Task 103: the list of changes and
/// its sheets are gone from the screens (the owner keeps the history for the lab only).
@MainActor @Observable final class RoomChangesModel {
    var errorMessage: String?
    /// Design batch E (review D, N1): the alert's title says what failed.
    var errorTitle = AlertTitles.changeNotSaved

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let editor: OpeningStateEditor?
    @ObservationIgnored private let projectID: UUID
    @ObservationIgnored private let roomID: UUID
    /// Called when the log's current value of a room-wide answer differs from the room form after an added change,
    /// so the form shows (and saves) what the log now says.
    @ObservationIgnored var onRoomWideValue: ((OpeningLogTarget, String) -> Void)?

    init(store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        self.store = store
        self.projectID = projectID
        self.roomID = roomID
        editor = OpeningStateLogStorage.logStore(for: store).map { OpeningStateEditor(store: $0, projectID: projectID, roomID: roomID) }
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
        guard let editor else { return }
        do {
            let added = try await editor.record(making: { _ in entries })
            let log = await editor.current
            if let room = try? await store.loadRoom(projectID: projectID, roomID: roomID) {
                for target in Set(added.map(\.target)) {
                    if let value = OpeningChangeForm.roomWideValueToApply(log: log, target: target, room: room) {
                        onRoomWideValue?(target, value)
                    }
                }
            }
        } catch {
            AppLog.persistence.error("Change not added: \(error.localizedDescription, privacy: .public)")
            errorTitle = AlertTitles.changeNotSaved
            errorMessage = "The change couldn't be saved: \(error.localizedDescription) Try again (the list is still as it was)."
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
