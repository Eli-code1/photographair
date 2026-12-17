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

/// A "Suggested placement". It is never stored as an annotation. Only a sampler the user places themself (or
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
    /// The model's short reason, sanitized. Nil when nothing usable was left; then `reasonNote` says so and the UI
    /// shows only the measured facts in `details`.
    public var reason: String?
    public var reasonNote: String?
    /// The candidate's measured facts as sentences, for "Why here?".
    public var details: [String]
    public var provenance: SuggestionProvenance

    public init(
        id: UUID,
        candidateID: String,
        rankLabel: String,
        position: CodableVector3,
        supportingObjectID: UUID?,
        surface: String,
        surfaceHeightAboveFloorMeters: Double,
        reason: String?,
        reasonNote: String?,
        details: [String],
        provenance: SuggestionProvenance
    ) {
        self.id = id
        self.candidateID = candidateID
        self.rankLabel = rankLabel
        self.position = position
        self.supportingObjectID = supportingObjectID
        self.surface = surface
        self.surfaceHeightAboveFloorMeters = surfaceHeightAboveFloorMeters
        self.reason = reason
        self.reasonNote = reasonNote
        self.details = details
        self.provenance = provenance
    }
}

public struct SamplerPlacementResult: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var status: SamplerPlacementStatus
    /// One plain sentence for the whole room.
    public var summary: String
    /// Best first, at most three.
    public var suggestions: [SamplerPlacementSuggestion]
    /// Always kept, so the user can read the measurements even when there is no suggestion. When the request was
    /// retried with fewer candidates, these are the facts of the last try.
    public var facts: PlacementRoomFacts
    public var generatedAt: Date
    /// Candidate counts sent to the model, in order (8, then 6, then 4 when the facts were too long). Empty when the
    /// model was not asked.
    public var candidateCountsTried: [Int]
    /// The count of the try that the model answered. Nil when it did not answer.
    public var candidateCountUsed: Int?
    /// Why there is no suggestion, in plain language, when the model could not be used or failed.
    public var failureReason: String?
    /// What the model returned before sanitizing, for the diagnostics screen.
    public var rawAnswer: PlacementReasonerAnswer?
    /// One plain sentence for each thing the sanitizer removed from the answer.
    public var removed: [String]
    /// The reasoner's error, kept in memory for the retry decision. Not encoded: `failureReason` carries it.
    var failure: PlacementReasonerError?

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, status, summary, suggestions, facts, generatedAt
        case candidateCountsTried, candidateCountUsed, failureReason, rawAnswer, removed
    }

    public init(
        schemaVersion: Int = SchemaVersion.current,
        roomID: UUID,
        status: SamplerPlacementStatus,
        summary: String,
        suggestions: [SamplerPlacementSuggestion],
        facts: PlacementRoomFacts,
        generatedAt: Date,
        candidateCountsTried: [Int],
        candidateCountUsed: Int?,
        failureReason: String?,
        rawAnswer: PlacementReasonerAnswer?,
        removed: [String]
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.status = status
        self.summary = summary
        self.suggestions = suggestions
        self.facts = facts
        self.generatedAt = generatedAt
        self.candidateCountsTried = candidateCountsTried
        self.candidateCountUsed = candidateCountUsed
        self.failureReason = failureReason
        self.rawAnswer = rawAnswer
        self.removed = removed
    }
}

/// Collects objective room facts and, when a language model is available, lets it choose among physically possible
/// spots. The package itself never chooses, ranks, or scores a spot.
public enum SamplerPlacementAdvisor {
    public static let noUsableReasonNote = "The model gave no usable reason."
    public static let disclaimer = "Suggested placements come from the on-device model reading the measured room facts. They are estimates, not a sampling protocol. Check them against your lab's guidelines."

    /// The candidate counts tried in turn when the facts are too long for the model's context.
    public static let candidateCountSteps = [8, 6, 4]

    /// Measured facts for the room and up to `maximumCandidates` spread-out spots (8 is the largest step).
    public static func facts(
        roomID: UUID,
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        samplerKind: String?,
        maximumCandidates: Int = 8
    ) -> PlacementRoomFacts {
        PlacementFactsBuilder.facts(roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind, maximumCandidates: maximumCandidates)
    }

    /// Builds the facts, asks the reasoner (nil when the device has no on-device model), and sanitizes the answer.
    /// When the reasoner reports that the facts were too long, it is asked again with 6 and then 4 candidates.
    public static func advise(
        roomID: UUID,
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        samplerKind: String?,
        reasoner: (any PlacementReasoner)?,
        now: Date
    ) async -> SamplerPlacementResult {
        var tried: [Int] = []
        var steps = candidateCountSteps[...]
        let firstCount = steps.popFirst() ?? PlacementCandidateGenerator.maximumCandidateCount
        var facts = self.facts(roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind, maximumCandidates: firstCount)
        while true {
            var result = await advise(facts: facts, reasoner: reasoner, now: now)
            tried += result.candidateCountsTried
            result.candidateCountsTried = tried
            guard result.failure == .contextTooLong else { return result }
            // A smaller cap that yields no fewer candidates cannot shorten the request.
            var smaller: PlacementRoomFacts?
            while smaller == nil, let count = steps.popFirst() {
                let next = self.facts(roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind, maximumCandidates: count)
                if next.candidates.count < facts.candidates.count { smaller = next }
            }
            guard let smaller else { return result }
            facts = smaller
        }
    }

    /// Asks the reasoner once with these facts and sanitizes its answer.
    public static func advise(facts: PlacementRoomFacts, reasoner: (any PlacementReasoner)?, now: Date) async -> SamplerPlacementResult {
        func result(
            _ status: SamplerPlacementStatus,
            _ suggestions: [SamplerPlacementSuggestion] = [],
            summary: String? = nil,
            failure: PlacementReasonerError? = nil,
            asked: Bool = false,
            raw: PlacementReasonerAnswer? = nil,
            removed: [String] = []
        ) -> SamplerPlacementResult {
            var built = SamplerPlacementResult(
                schemaVersion: SchemaVersion.current, roomID: facts.roomID, status: status,
                summary: summary ?? self.summary(for: status), suggestions: suggestions, facts: facts, generatedAt: now,
                candidateCountsTried: asked ? [facts.candidates.count] : [],
                candidateCountUsed: raw == nil ? nil : facts.candidates.count,
                failureReason: failure?.plainReason, rawAnswer: raw, removed: removed
            )
            built.failure = failure
            return built
        }
        guard facts.isScanned else { return result(.notScanned) }
        guard !facts.candidates.isEmpty else { return result(.noCandidates) }
        guard let reasoner else { return result(.reasonerUnavailable) }
        let answer: PlacementReasonerAnswer
        do {
            answer = try await reasoner.choosePlacement(for: facts)
        } catch {
            let failure = (error as? PlacementReasonerError) ?? (error is CancellationError ? .cancelled : .failed)
            AppLog.app.info("Placement reasoner gave no answer: \(String(describing: failure), privacy: .public)")
            return result(failure.meansUnavailable ? .reasonerUnavailable : .reasonerFailed, failure: failure, asked: true)
        }
        let review = PlacementAnswerSanitizer.review(answer, facts: facts)
        guard let sanitized = review.result else {
            return result(.answerRejected, asked: true, raw: answer, removed: review.removals)
        }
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
                reasonNote: choice.reason == nil ? noUsableReasonNote : nil,
                details: candidate.lines,
                provenance: SuggestionProvenance()
            )
        }
        return result(.suggested, suggestions, summary: sanitized.overall, asked: true, raw: answer, removed: review.removals)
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
    /// Not cryptographic; it only has to be repeatable. The line review of 2026-12-16: a position past what a whole
    /// number of millimeters holds (a corrupt file) counts as the largest one, so it can't stop the app.
    static func deterministicID(roomID: UUID, position: SIMD3<Float>) -> UUID {
        let millimeters = [position.x, position.y, position.z].map { value -> Int in
            let scaled = (Double(value) * 1000).rounded()
            guard scaled.isFinite, abs(scaled) < 9e18 else { return scaled < 0 ? Int.min : Int.max }
            return Int(scaled)
        }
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
