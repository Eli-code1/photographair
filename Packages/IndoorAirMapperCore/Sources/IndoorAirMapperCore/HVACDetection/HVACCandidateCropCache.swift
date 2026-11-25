import Foundation
import simd

/// Keeps one small image per tracked candidate: the most recent crop for the opt-in training data
/// (spec §44, `store`), or the best thumbnail for the review screen (`storeBest`). At most one per
/// candidate is ever held (spec §150), and the image of a candidate that is gone is dropped.
public struct HVACCandidateCropCache<Crop: Sendable>: Sendable {
    private struct Entry: Sendable {
        var crop: Crop
        var quality: Float
    }

    private var crops: [UUID: Entry] = [:]

    public init() {}

    public var count: Int { crops.count }
    public var candidateIDs: Set<UUID> { Set(crops.keys) }
    public var entries: [(id: UUID, crop: Crop)] { crops.map { ($0.key, $0.value.crop) } }

    /// Without the candidate's id, the crop goes to the candidate nearest to the observation's center within the
    /// tracker's merge distance (bug hunt 2: the scan uses `store(_:for:)`, the id `ingest` returns). A crop
    /// with no such candidate (for example an observation near a rejected spot) is not kept.
    public mutating func store(_ crop: Crop, observationCenter: SIMD3<Float>, candidates: [HVACCandidate]) {
        guard let id = Self.owner(of: observationCenter, in: candidates) else { return }
        crops[id] = Entry(crop: crop, quality: 0)
    }

    /// Keeps `crop` only when its candidate has none yet or has one of lower `quality` (Vision confidence).
    public mutating func storeBest(_ crop: Crop, quality: Float, observationCenter: SIMD3<Float>, candidates: [HVACCandidate]) {
        guard quality.isFinite, let id = Self.owner(of: observationCenter, in: candidates) else { return }
        if let existing = crops[id], existing.quality >= quality { return }
        crops[id] = Entry(crop: crop, quality: quality)
    }

    /// Bug hunt 2: the crop of a sighting the tracker joined to `candidateID` (`HVACCandidateTracker.ingest`).
    public mutating func store(_ crop: Crop, for candidateID: UUID) {
        crops[candidateID] = Entry(crop: crop, quality: 0)
    }

    /// Bug hunt 2: as `storeBest`, for the candidate the tracker joined the sighting to.
    public mutating func storeBest(_ crop: Crop, quality: Float, for candidateID: UUID) {
        guard quality.isFinite else { return }
        if let existing = crops[candidateID], existing.quality >= quality { return }
        crops[candidateID] = Entry(crop: crop, quality: quality)
    }

    public func crop(for candidateID: UUID) -> Crop? {
        crops[candidateID]?.crop
    }

    public func quality(for candidateID: UUID) -> Float? {
        crops[candidateID]?.quality
    }

    @discardableResult
    public mutating func removeCrop(for candidateID: UUID) -> Crop? {
        crops.removeValue(forKey: candidateID)?.crop
    }

    private static func owner(of observationCenter: SIMD3<Float>, in candidates: [HVACCandidate]) -> UUID? {
        candidates
            .map { (id: $0.id, distance: simd_distance($0.center.simd, observationCenter)) }
            .filter { $0.distance.isFinite && $0.distance <= HVACDetectionConstants.mergeDistanceMeters }
            .min { $0.distance < $1.distance }?
            .id
    }

    public mutating func retainOnly(candidateIDs: Set<UUID>) {
        crops = crops.filter { candidateIDs.contains($0.key) }
    }

    public mutating func removeAll() {
        crops.removeAll()
    }
}
