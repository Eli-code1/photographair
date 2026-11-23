import Foundation
import IndoorAirMapperCore

/// Task 62: the picture of an answered candidate is kept under answered-pictures/ before the
/// candidate's own picture goes away (`HVACAnsweredPictures`).
extension HVACDetectionPipeline {
    /// Call with the answer before the candidate is resolved: its picture is still on disk then.
    /// The stored picture comes first, since that is the one the look judged; a picture this
    /// session holds but has not written yet is used when there is none on disk. One line in the
    /// flight recorder either way.
    func keepAnsweredPicture(of entry: HVACAnswerEntry) async {
        guard entry.outcome != .rejectionTakenBack else { return }
        let room = RoomKey(projectID: entry.projectID, roomID: entry.roomID)
        var jpeg: Data?
        var orientation: HVACThumbnailOrientation?
        if let candidateID = entry.candidateID {
            if let url = await store.candidateThumbnailURL(candidateID: candidateID, projectID: room.projectID, roomID: room.roomID) {
                jpeg = try? Data(contentsOf: url)
                if jpeg != nil {
                    let document = try? await loadSavedDocument(of: room)
                    orientation = document?.thumbnails.first(where: { $0.candidateID == candidateID })?.orientation
                }
            }
            if jpeg == nil, currentRoom == room, let crop = thumbnails.crop(for: candidateID) {
                jpeg = crop.jpeg
                orientation = crop.orientation
            }
        }
        let roomDirectory = await store.roomDirectoryURL(projectID: room.projectID, roomID: room.roomID)
        let picture = jpeg
        let pictureOrientation = orientation
        let result = await Task.detached(priority: .utility) {
            HVACAnsweredPictures.keep(entry, jpeg: picture, roomDirectory: roomDirectory, orientation: pictureOrientation)
        }.value
        AppLog.record("hvac", HVACAnsweredPictures.recordLine(result, entry: entry))
    }
}
