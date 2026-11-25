import Foundation

/// Audit PLACE-6 and REV-2: airflow.json keeps the last estimate, and the export and the upload send it as it is
/// stored. Only Review in 3D works an estimate out, so every save that changes what an estimate is made from (the
/// vents, the doors' and windows' states, the room's walls) takes the old estimate out of the file. The
/// settings stay, so Review in 3D works out a new one the next time it opens with airflow on.
public enum AirflowEstimateExpiry {
    /// True when the vents differ, the part of annotations.json an estimate reads. Samplers, photos, measurements and a
    /// door's name or hinge don't move air (a door's state is in its change log, which `OpeningStateEditor` clears for).
    public static func changesAirflow(from old: RoomAnnotations, to new: RoomAnnotations) -> Bool {
        old.hvac != new.hvac
    }

    /// Takes the estimate out of the room's airflow.json. Returns true when one was there and the file was written.
    /// A room without an estimate is not touched. A file that can't be read or written is logged; the save that
    /// called this has already succeeded and stays.
    @discardableResult
    public static func clear(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> Bool {
        do {
            var document = try await store.loadAirflow(projectID: projectID, roomID: roomID)
            guard document.estimate != nil else { return false }
            document.estimate = nil
            try await store.saveAirflow(document, projectID: projectID)
            AppLog.record("airflow", "estimate taken out of airflow.json: what it was made from changed")
            return true
        } catch {
            AppLog.airflow.error("airflow.json estimate could not be taken out: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
