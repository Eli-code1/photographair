import Foundation

/// Task b85: vent-moves.json of an exported room, the room's record as it is on the iPad.
enum VentMoveExport {
    /// The room's log, an empty one for a room without moves or a store without logs, so every room folder has
    /// the same files. A log that exists but can't be read fails the room's export, because leaving it out
    /// would silently lose the record.
    static func file(store: any ProjectStoring, room: RoomRecord, projectID: UUID) async throws -> (name: String, data: Data) {
        var log = VentMoveLog(roomID: room.id)
        if let logStore = VentMoveLogStorage.logStore(for: store) {
            do {
                log = try await logStore.loadVentMoveLog(projectID: projectID, roomID: room.id)
            } catch {
                AppLog.export.error("Room \(room.id.uuidString, privacy: .public): \(VentMoveLog.fileName, privacy: .public) could not be read")
                throw ExportError.failedToExportRoom(roomName: room.name)
            }
        }
        do {
            return (VentMoveLog.fileName, try JSONCoding.encoder().encode(log))
        } catch {
            throw ExportError.failedToEncodeMetadata(file: VentMoveLog.fileName)
        }
    }

    /// The README section. Starts and ends without a blank line; the README puts it between sections.
    static let readmeSection = """
        VENTS MOVED INTO THE ROOM

        A vent (supply, return, or exhaust) saved outside the room model is moved into the room:
        onto the nearest point of the surface it belongs on (the ceiling, a wall, or the floor,
        judged by the way it faces), 5 mm in front of it, facing into the room. annotations.json
        and hvac.csv hold the vent where it is now. Every move is kept in the room's record, so
        what causes them can be found. A room without a scan has no room model, and its vents are
        never moved. The app never says on a screen that a vent was moved.

        rooms/<room>/
          vent-moves.json     schemaVersion 1, roomID, and records, oldest first. An empty list
                              for a room where no vent was moved.

        Each record:
          id, recordedAt          The record and when it was made.
          hvacID, ventType        The vent (its id in annotations.json) and its type.
          source                  Where it was being saved when it was found outside:
                                  cameraPlacement, cameraMove, turned (Rotate on the camera
                                  screen), edited, scanOutlineKept (an outline tapped during the
                                  scan), scanCandidateKept (found by the app and kept),
                                  reviewPlacement, reviewMove (Review in 3D), roomOpened (saved
                                  outside before, found when the room was opened), or
                                  estimateFallback (the Estimated Air Movement still had to put
                                  it on a surface; its saved place was not changed).
          placementMethod, detectionMethod  From the vent, as in annotations.json.
          from, to                Its place before and after, x, y, z in meters.
          distanceMeters          How far it moved.
          surface                 ceiling, wall, or floor.
          outside                 Which way it was outside: outsideWalls, aboveCeiling,
                                  belowFloor. Empty for an estimateFallback of a vent inside the
                                  room that faces into a surface close in front of it.
          surfaceDistanceMeters   From its saved place to the nearest part of that surface in the
                                  room model.
          surfaceNearby           true when that was 0.5 m or less.
          turnedToFaceRoom        true when it faced away from the room and was turned.
          far                     true for a move of more than 0.5 m.
          appBuild                The app's build number.
        """
}
