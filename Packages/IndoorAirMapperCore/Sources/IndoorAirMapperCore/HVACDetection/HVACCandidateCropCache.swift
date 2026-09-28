import Foundation
import simd

/// Keeps the most recent image crop of each tracked candidate, for the opt-in training data
/// (spec §44). At most one crop per candidate is ever held (spec §150), and a crop whose candidate
/// is gone is dropped. Only used while `FeatureFlags.hvacTrainingDataCapture` is on.
public struct HVACCandidateCropCache<Crop: Sendable>: Sendable {
    private var crops: [UUID: Crop] = [:]

    public init() {}

    public var count: Int { crops.count }

    /// The tracker does not say which candidate absorbed an observation, so the crop goes to the
    /// candidate nearest to the observation's center within the tracker's merge distance. A crop
    /// with no such candidate (for example an observation near a rejected spot) is not kept.
    public mutating func store(_ crop: Crop, observationCenter: SIMD3<Float>, candidates: [HVACCandidate]) {
        let nearest = candidates
            .map { (id: $0.id, distance: simd_distance($0.center.simd, observationCenter)) }
            .filter { $0.distance.isFinite && $0.distance <= HVACDetectionConstants.mergeDistanceMeters }
            .min { $0.distance < $1.distance }
        guard let nearest else { return }
        crops[nearest.id] = crop
    }

    public func crop(for candidateID: UUID) -> Crop? {
        crops[candidateID]
    }

    @discardableResult
    public mutating func removeCrop(for candidateID: UUID) -> Crop? {
        crops.removeValue(forKey: candidateID)
    }

    public mutating func retainOnly(candidateIDs: Set<UUID>) {
        crops = crops.filter { candidateIDs.contains($0.key) }
    }

    public mutating func removeAll() {
        crops.removeAll()
    }
}
