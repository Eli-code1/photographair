import Foundation

/// Which candidate thumbnails are really on disk (Task 18 review). A thumbnail counts as written
/// only after its write returned without an error, so a failed write is tried again with the next
/// save, and hvac-candidates.json never describes a picture file that was not saved.
public struct HVACThumbnailLedger: Sendable {
    private var written: [UUID: Float] = [:]

    public init() {}

    /// True when the thumbnail of this quality (Vision confidence) is not on disk yet.
    public func needsWrite(_ candidateID: UUID, quality: Float) -> Bool {
        written[candidateID] != quality
    }

    public func isWritten(_ candidateID: UUID) -> Bool {
        written[candidateID] != nil
    }

    public mutating func recordWritten(_ candidateID: UUID, quality: Float) {
        written[candidateID] = quality
    }

    public mutating func forget(_ candidateID: UUID) {
        written[candidateID] = nil
    }

    public mutating func removeAll() {
        written = [:]
    }

    /// The infos whose picture files were written.
    public func writtenInfos(from infos: [HVACCandidateThumbnailInfo]) -> [HVACCandidateThumbnailInfo] {
        infos.filter { isWritten($0.candidateID) }
    }
}

public enum HVACThumbnailWriter {
    /// Writes each thumbnail and returns the candidates whose write succeeded. A failure is
    /// reported only by leaving the candidate out; the caller logs it without any image data.
    public static func write(_ items: [(candidateID: UUID, data: Data)], store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> Set<UUID> {
        var succeeded = Set<UUID>()
        for item in items {
            do {
                try await store.saveCandidateThumbnail(item.data, candidateID: item.candidateID, projectID: projectID, roomID: roomID)
                succeeded.insert(item.candidateID)
            } catch {
                continue
            }
        }
        return succeeded
    }

    /// The candidates among `candidateIDs` whose thumbnail file exists.
    public static func existingThumbnails(among candidateIDs: [UUID], store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> Set<UUID> {
        var found = Set<UUID>()
        for id in candidateIDs where await store.candidateThumbnailURL(candidateID: id, projectID: projectID, roomID: roomID) != nil {
            found.insert(id)
        }
        return found
    }
}

public extension HVACCandidatesDocument {
    /// The same document without thumbnail entries whose picture file is gone.
    func keepingThumbnails(withFiles candidateIDs: Set<UUID>) -> HVACCandidatesDocument {
        var copy = self
        copy.thumbnails = thumbnails.filter { candidateIDs.contains($0.candidateID) }
        return copy
    }
}
