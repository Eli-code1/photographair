import Foundation
import IndoorAirMapperCore

/// Task 30: after a scan is saved, the doors' open or closed values the scan saw are logged as
/// their starting values ("from the scan"). A failure is logged only: the scan itself is saved,
/// and the drawing reads the scan's values from the room model anyway.
enum OpeningScanRecorder {
    static func record(store: any ProjectStoring, projectID: UUID, geometry: RoomGeometry, previous: RoomRecord, updated: RoomRecord, at date: Date) async {
        guard let logStore = OpeningStateLogStorage.logStore(for: store) else { return }
        let annotations = (try? await store.loadAnnotations(projectID: projectID, roomID: updated.id)) ?? RoomAnnotations(roomID: updated.id)
        let names = OpeningNumbering.names(in: geometry, annotations: annotations)
        let editor = OpeningStateEditor(store: logStore, projectID: projectID, roomID: updated.id)
        do {
            let entries = try await editor.recordScan(geometry: geometry, names: names, previous: previous, updated: updated, at: date)
            AppLog.scan.info("Logged \(entries.count, privacy: .public) door states from the scan")
        } catch {
            AppLog.scan.error("Door states from the scan not logged: \(error.localizedDescription, privacy: .public)")
        }
    }
}
