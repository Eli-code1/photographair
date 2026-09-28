import Foundation
import IndoorAirMapperCore

/// Task 30: door and window states for a drawing of the room that only shows them (the HVAC
/// candidate room view). A room or log that cannot be read leaves the doors as the scan left them.
enum RoomOpeningsLoader {
    static func load(store: any ProjectStoring, projectID: UUID, roomID: UUID, geometry: RoomGeometry?, annotations: RoomAnnotations) async -> RoomOpenings {
        let room = try? await store.loadRoom(projectID: projectID, roomID: roomID)
        var log = OpeningStateLog(roomID: roomID)
        if let logStore = OpeningStateLogStorage.logStore(for: store) {
            do {
                log = try await logStore.loadOpeningStateLog(projectID: projectID, roomID: roomID)
            } catch {
                AppLog.persistence.error("opening-states.json could not be read: \(error.localizedDescription, privacy: .public)")
            }
        }
        return RoomOpenings(room: room, geometry: geometry, annotations: annotations, log: log)
    }
}
