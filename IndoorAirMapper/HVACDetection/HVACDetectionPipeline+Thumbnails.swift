import Foundation
import IndoorAirMapperCore

/// The review screen's access to candidate thumbnails (Task 18).
extension HVACDetectionPipeline {
    /// The thumbnail bytes and their info for every candidate of the room that has one: from this
    /// session's memory while the room is being detected, otherwise from candidate-thumbnails/ and
    /// hvac-candidates.json. Candidates without a thumbnail (older data) are simply missing.
    /// Task 41: every picture comes with its look; a picture of an older file, or one not saved
    /// yet, gets it here, once per picture, off the main thread. Task 52: so does one that has the
    /// labels but not the look of MobileCLIP.
    func thumbnailSources(projectID: UUID, roomID: UUID) async -> [UUID: (data: Data, info: HVACCandidateThumbnailInfo)] {
        var result: [UUID: (data: Data, info: HVACCandidateThumbnailInfo)] = [:]
        let room = RoomKey(projectID: projectID, roomID: roomID)
        if currentRoom == room {
            for (id, thumbnail) in thumbnails.entries {
                result[id] = (thumbnail.jpeg, thumbnail.info(candidateID: id))
            }
        }
        let infos: [HVACCandidateThumbnailInfo]
        if let roomMemory = memory[roomID] {
            infos = roomMemory.carriedThumbnails
        } else {
            infos = (try? await loadSavedDocument(of: room))?.thumbnails ?? []
        }
        for info in infos where result[info.candidateID] == nil {
            guard let url = await store.candidateThumbnailURL(candidateID: info.candidateID, projectID: projectID, roomID: roomID),
                  let data = try? Data(contentsOf: url) else { continue }
            result[info.candidateID] = (data, info)
        }
        await makeLooks(for: result.compactMap { id, source in
            Self.lacksLook(source.info) ? (id, source.info.visionConfidence, source.data) : nil
        })
        return result.mapValues { ($0.data, withLook($0.info)) }
    }

    /// Bytes of all thumbnails held in memory, for the device self test.
    var thumbnailMemoryBytes: Int {
        thumbnails.entries.reduce(0) { $0 + $1.crop.jpeg.count }
    }
}
