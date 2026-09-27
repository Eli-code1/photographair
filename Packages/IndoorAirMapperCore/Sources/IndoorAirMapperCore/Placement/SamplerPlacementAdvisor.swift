import Foundation
import simd

public enum SamplerPlacementStatus: String, Codable, Sendable {
    case suggested
    case notScanned
    case noCandidates
    /// No on-device language model on this iPad. There is deliberately no rule-based fallback.
    case reasonerUnavailable
    case reasonerFailed
    /// The model answered, but nothing in the answer matched the room facts.
    case answerRejected
}

/// Every suggestion is advice from a language model reading measured facts, never an observation (spec §4, §176).
public struct SuggestionProvenance: Codable, Hashable, Sendable {
    public var method: String
    public var estimated: Bool

    public init(method: String = SuggestionProvenance.languageModelMethod, estimated: Bool = true) {
        self.method = method
        self.estimated = estimated
    }

    public static let languageModelMethod = "onDeviceLanguageModelFromRoomFacts"
}

/// A "Suggested placement". It is never stored as an annotation. Only a sampler the user places himself (or
/// accepts from here, recorded as `manualEntry` with a note) becomes one.
public struct SamplerPlacementSuggestion: Codable, Equatable, Sendable, Identifiable {
    /// Deterministic from the room and the position.
    public var id: UUID
    /// The candidate's id in the facts ("C3").
    public var candidateID: String
    /// "Best spot" for the first, "Also good" for the others.
    public var rankLabel: String
    /// Center of the sampler's base, ARKit world meters.
    public var position: CodableVector3
    /// Nil for the floor.
    public var supportingObjectID: UUID?
    /// "floor" or "top of F3 table".
    public var surface: String
    public var surfaceHeightAboveFloorMeters: Double
    /// The model's short reason, sanitized. The headline in the list.
    public var reason: String
    /// The candidate's measured facts as sentences, for "Why here?".
    public var details: [String]
    public var provenance: SuggestionProvenance
}

public struct SamplerPlacementResult: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var status: SamplerPlacementStatus
    /// One plain sentence for the whole room.
    public var summary: String
    /// Best first, at most three.
    public var suggestions: [SamplerPlacementSuggestion]
    /// Always kept, so the user can read the measurements even when there is no suggestion.
    public var facts: PlacementRoomFacts
    public var generatedAt: Date
}

/// Collects objective room facts and, when a language model is available, lets it choose among physically possible
/// spots. The package itself never chooses, ranks, or scores a spot.
public enum SamplerPlacementAdvisor {
    public static let disclaimer = "Suggested placements come from the on-device model reading the measured room facts. They are estimates, not a sampling protocol. Check them against your lab's guidelines."

    /// Measured facts for the room and up to `PlacementCandidateGenerator.maximumCandidateCount` spread-out spots.
    public static func facts(roomID: UUID, geometry: RoomGeometry?, annotations: RoomAnnotations, samplerKind: String?) -> PlacementRoomFacts {
        PlacementFactsBuilder.facts(roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind)
    }

    /// Asks the reasoner (nil when the device has no on-device model) and sanitizes its answer.
    public static func advise(facts: PlacementRoomFacts, reasoner: (any PlacementReasoner)?, now: Date) async -> SamplerPlacementResult {
        func result(_ status: SamplerPlacementStatus, _ suggestions: [SamplerPlacementSuggestion] = [], summary: String? = nil) -> SamplerPlacementResult {
            SamplerPlacementResult(
                schemaVersion: SchemaVersion.current, roomID: facts.roomID, status: status,
                summary: summary ?? self.summary(for: status), suggestions: suggestions, facts: facts, generatedAt: now
            )
        }
        guard facts.isScanned else { return result(.notScanned) }
        guard !facts.candidates.isEmpty else { return result(.noCandidates) }
        guard let reasoner else { return result(.reasonerUnavailable) }
        let answer: PlacementReasonerAnswer
        do {
            answer = try await reasoner.choosePlacement(for: facts)
        } catch {
            AppLog.app.error("Placement reasoner failed: \(String(describing: type(of: error)), privacy: .public)")
            return result(.reasonerFailed)
        }
        guard let sanitized = PlacementAnswerSanitizer.sanitize(answer, facts: facts) else { return result(.answerRejected) }
        let suggestions = sanitized.choices.enumerated().compactMap { index, choice -> SamplerPlacementSuggestion? in
            guard let candidate = facts.candidates.first(where: { $0.id == choice.candidateID }) else { return nil }
            return SamplerPlacementSuggestion(
                id: deterministicID(roomID: facts.roomID, position: candidate.position.simd),
                candidateID: candidate.id,
                rankLabel: index == 0 ? "Best spot" : "Also good",
                position: candidate.position,
                supportingObjectID: candidate.supportingObjectID,
                surface: candidate.surface,
                surfaceHeightAboveFloorMeters: candidate.surfaceHeightAboveFloorMeters,
                reason: choice.reason,
                details: candidate.lines,
                provenance: SuggestionProvenance()
            )
        }
        return result(.suggested, suggestions, summary: sanitized.overall)
    }

    static func summary(for status: SamplerPlacementStatus) -> String {
        switch status {
        case .suggested: return "Suggested spots are listed first choice first."
        case .notScanned: return "Scan the room first. Suggestions need the scanned room."
        case .noCandidates: return "No flat surface in the scan fits the sampler, so there is nothing to choose from."
        case .reasonerUnavailable: return "No suggestion is available on this iPad. The measured room facts are shown instead."
        case .reasonerFailed: return "The on-device model did not answer, so no suggestion was made."
        case .answerRejected: return "The on-device model's answer did not match the room facts, so no suggestion was made."
        }
    }

    /// A version 8 layout UUID from the room and the position rounded to millimeters (two 64-bit FNV-1a hashes).
    /// Not cryptographic; it only has to be repeatable.
    static func deterministicID(roomID: UUID, position: SIMD3<Float>) -> UUID {
        let millimeters = [position.x, position.y, position.z].map { Int(($0 * 1000).rounded()) }
        let key = "\(roomID.uuidString)|\(millimeters[0])|\(millimeters[1])|\(millimeters[2])"
        func fnv1a(_ offset: UInt64) -> UInt64 {
            key.utf8.reduce(offset) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
        }
        let high = fnv1a(0xCBF2_9CE4_8422_2325)
        let low = fnv1a(0x8422_2325_CBF2_9CE4)
        var bytes = (0..<8).map { UInt8(truncatingIfNeeded: high >> (56 - 8 * $0)) }
            + (0..<8).map { UInt8(truncatingIfNeeded: low >> (56 - 8 * $0)) }
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
