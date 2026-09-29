import Foundation

/// What the detection writes to hvac-candidates.json (Task 36).
///
/// - `shown`: the stable candidates `HVACCandidateSelection` keeps, as they were measured.
/// - `unshown`: every other candidate the app saw, each once, with the status `seenNotShown`:
///   the stable ones the rules set aside, with their reason, and those that never became stable
///   (`notSeenEnough`, unless an earlier save gave another reason). The most recently seen come
///   first, at most `maximumUnshownCandidatesKept`. A vent added by hand can still find them.
public struct HVACCandidateFileContents: Equatable, Sendable {
    public var shown: [HVACCandidate]
    public var unshown: [HVACCandidate]

    public static func make(
        published: [HVACCandidate],
        notStable: [HVACCandidate],
        carriedUnshown: [HVACCandidate],
        rules: HVACCandidateRoomRules?
    ) -> HVACCandidateFileContents {
        let selection = HVACCandidateSelection.select(published, rules: rules)
        var reasons: [UUID: HVACCandidateSetAsideReason] = [:]
        for item in selection.setAside { reasons[item.candidate.id] = item.reason }

        let shown = published.filter { reasons[$0.id] == nil }
        var unshown: [HVACCandidate] = published.compactMap { candidate in
            guard let reason = reasons[candidate.id] else { return nil }
            var copy = candidate
            copy.setAsideReason = reason
            return copy
        }
        var seen = Set(published.map(\.id))
        for candidate in notStable + carriedUnshown where !seen.contains(candidate.id) {
            seen.insert(candidate.id)
            var copy = candidate
            copy.setAsideReason = candidate.setAsideReason ?? .notSeenEnough
            unshown.append(copy)
        }
        let ordered = unshown.enumerated()
            .sorted { $0.element.lastSeen != $1.element.lastSeen ? $0.element.lastSeen > $1.element.lastSeen : $0.offset < $1.offset }
            .prefix(HVACAnswerLearningConstants.maximumUnshownCandidatesKept)
            .map { entry -> HVACCandidate in
                var copy = entry.element
                copy.status = .seenNotShown
                return copy
            }
        return HVACCandidateFileContents(shown: shown, unshown: ordered)
    }
}
