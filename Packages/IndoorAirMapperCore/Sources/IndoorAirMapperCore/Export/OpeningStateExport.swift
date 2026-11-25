import Foundation

/// A door's or window's state at export time, as the app shows it.
struct ExportOpeningCurrentState: Codable, Equatable, Sendable {
    var surfaceID: UUID
    var name: String
    var surfaceKind: SurfaceKind
    var state: SurfaceOpeningState
    /// own, roomWide, scan, or none.
    var basis: OpeningStateBasis
}

/// opening-states.json of an exported room: the whole change log, and the states it adds up to.
struct ExportOpeningStatesDocument: Codable, Equatable, Sendable {
    var schemaVersion = SchemaVersion.current
    var roomID: UUID
    var entries: [OpeningStateLogEntry]
    var currentStates: [ExportOpeningCurrentState]
}

/// Task 30: the change log of doors, windows, and the room-wide answers in the export, as
/// opening-states.csv (one row per entry) and opening-states.json.
enum OpeningStateExport {
    static let csvFileName = "opening-states.csv"
    static let jsonFileName = OpeningStateLog.fileName
    static let csvHeader = "room_id,entry_id,entry_kind,target,surface_id,target_name,surface_kind,old_value,new_value,occurred_at,recorded_at,source,refers_to_entry_id,note"

    /// Rows in the order the entries were recorded, the order of the log file.
    static func csv(roomID: String, log: OpeningStateLog) -> String {
        var lines = [csvHeader]
        for entry in log.entries {
            let fields = [
                roomID, entry.id.uuidString, entry.kind.rawValue, entry.target.kind.rawValue, entry.target.surfaceID?.uuidString ?? "",
                entry.targetName, entry.surfaceKind?.rawValue ?? "", entry.oldValue ?? "", entry.newValue ?? "",
                timestamp(entry.occurredAt), timestamp(entry.recordedAt), entry.source.rawValue,
                entry.refersToEntryID?.uuidString ?? "", entry.note ?? "",
            ]
            lines.append(fields.map(CSVExporter.escape).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    static func document(room: RoomRecord, geometry: RoomGeometry?, annotations: RoomAnnotations, log: OpeningStateLog) -> ExportOpeningStatesDocument {
        let openings = RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: log)
        return ExportOpeningStatesDocument(
            roomID: room.id,
            entries: log.entries,
            currentStates: openings.items.map {
                ExportOpeningCurrentState(surfaceID: $0.id, name: $0.name, surfaceKind: $0.kind, state: $0.resolved.state, basis: $0.resolved.basis)
            }
        )
    }

    /// Both files of one room. A store without a change log exports an empty one, so every room
    /// folder has the same files. A log that exists but cannot be read fails the room's export,
    /// because leaving it out would silently lose the history.
    static func files(store: any ProjectStoring, room: RoomRecord, projectID: UUID, folderName: String, geometry: RoomGeometry?, annotations: RoomAnnotations) async throws -> [(name: String, data: Data)] {
        var log = OpeningStateLog(roomID: room.id)
        if let logStore = OpeningStateLogStorage.logStore(for: store) {
            do {
                log = try await logStore.loadOpeningStateLog(projectID: projectID, roomID: room.id)
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): opening-states.json could not be read")
                throw ExportError.roomFileUnreadable(roomName: room.name, file: OpeningStateLog.fileName)
            }
        }
        let json: Data
        do {
            json = try JSONCoding.encoder().encode(document(room: room, geometry: geometry, annotations: annotations, log: log))
        } catch {
            throw ExportError.failedToEncodeMetadata(file: jsonFileName)
        }
        return [(csvFileName, Data(csv(roomID: folderName, log: log).utf8)), (jsonFileName, json)]
    }

    private static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// The README section. Starts and ends without a blank line; the README puts it between sections.
    static let readmeSection = """
        DOOR AND WINDOW STATES

        Each door and window can have its own state: open, partiallyOpen, closed, doesNotOpen (a
        window that cannot be opened), or unknown. A door or window without its own state follows
        the room's answer for all doors or all windows in room.json, and a door without either
        starts from what the room scan saw. Every change of a state is kept, never overwritten.
        The Estimated Air Movement treats a partly open door or window as open.

        rooms/<room>/
          opening-states.csv  One row per entry of the change log, in the order the entries were
                              made: room_id, entry_id, entry_kind, target, surface_id,
                              target_name, surface_kind, old_value, new_value, occurred_at,
                              recorded_at, source, refers_to_entry_id, note.
          opening-states.json The same entries (schemaVersion 1), plus currentStates: every door
                              and window with its name, its state at export time, and basis
                              (own: set for it, roomWide: the room answer, scan: from the room
                              scan, none: not known).

        entry_kind     change: a new state. correction: replaces the state of an earlier wrong
                       entry, named in refers_to_entry_id; the wrong entry stays. note: a note
                       added later to the entry in refers_to_entry_id, with no new state.
        target         surface (one door or window, surface_id is its id in room-geometry.json),
                       allDoors, allWindows, or hvacRunning (is the heating or air conditioning
                       running: on, off, unknown).
        target_name    The name when the entry was made, for example Door 2.
        old_value      The state before, empty when it was not recorded.
        occurred_at    When the change happened. It can be earlier than recorded_at when the
                       user added a change afterwards.
        source         user (set in the app) or scan (from the room scan).
        The current state of a target is its last entry by occurred_at that no correction
        replaced.

        annotations.json lists under openings the doors and windows that the user named or drew
        another way. The list is left out when there are none. Only doors and windows of
        room-geometry.json are listed.
          surfaceID      The id of the door or window in room-geometry.json.
          name           The name the user gave. Left out when the user gave none.
          hingeFlipped   true when the user moved the hinge to the other edge. Left out
                         otherwise.
          swingFlipped   true when the user turned the swing to the other side. Left out
                         otherwise.
        The room scan does not record where the hinge of a door is or which way the door swings.
        The app draws a guess. hingeFlipped and swingFlipped are the user's choice for the
        drawing. They are not a measurement.
        """
}
