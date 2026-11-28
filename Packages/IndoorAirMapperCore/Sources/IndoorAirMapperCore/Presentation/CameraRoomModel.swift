import Foundation

/// Task 133: the room model every camera screen uses. The session's live world is held on the scan's own frame, and
/// every position taken with the camera (samplers, vents, the CO2 sensor's Place Here, the vent search's candidates)
/// lies in it. When the end of the scan measured that RoomPlan's model lies off that frame (`ScanFrameOffset` in
/// `scan-alignment.json`, up to 30 cm and 5 degrees), what is drawn or decided from the model in the camera (the green
/// and its patches, the guide's walls, door gaps and furniture, the live tops, the vent plates, an offered outline,
/// Line Up by Corners, the vent search's room rules) has to use the model moved into the scan's frame, or it lands off
/// the real room by the offset. The position check already does (`ScanAlignmentGate.verifyFrame`), through this same
/// rule, so the offset is applied once and in one place.
///
/// Nothing stored changes: room-geometry.json and the export keep the model as RoomPlan made it.
public enum CameraRoomModel {
    /// The saved model in the scan's frame: moved by the room's `scanFrameOffset` when it has one, else the saved
    /// model itself, to the bit (a room scanned before task 118, or whose offset came out weak, within 2 cm or not
    /// measured).
    public static func inTheScanFrame(_ saved: RoomGeometry?, alignment: ScanAlignmentDocument?) -> RoomGeometry? {
        saved?.inTheFrameOfTheScan(alignment?.scanFrameOffset)
    }

    /// The room's `scan-alignment.json`, read as the position check reads it: nil when it is missing, can't be read, or
    /// belongs to another room. Then nothing is moved, as the position check moves nothing.
    public static func alignment(from data: Data?, roomID: UUID) -> ScanAlignmentDocument? {
        guard let data, let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data),
              document.roomID == roomID else { return nil }
        return document
    }
}

public extension ProjectStoring {
    /// Task 133: the room model for a camera screen, read once when the screen opens (`CameraRoomModel`). Throws as
    /// `loadGeometry` does; nil for a room without a model.
    func loadGeometryInTheScanFrame(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? {
        guard let saved = try await loadGeometry(projectID: projectID, roomID: roomID) else { return nil }
        let alignment = CameraRoomModel.alignment(from: await loadArtifact(.scanAlignment, projectID: projectID, roomID: roomID), roomID: roomID)
        return CameraRoomModel.inTheScanFrame(saved, alignment: alignment)
    }
}
