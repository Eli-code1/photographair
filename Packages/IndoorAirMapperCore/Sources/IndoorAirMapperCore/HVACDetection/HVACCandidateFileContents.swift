import Foundation

/// What the detection writes to hvac-candidates.json (Task 36).
///
/// - `shown`: the stable candidates `HVACCandidateSelection` keeps, as they were measured.
/// - `unshown`: every other candidate the app saw, each once, with the status `seenNotShown`:
///   the stable ones the rules set aside, with their reason, and those that never became stable
///   (`notSeenEnough`, unless an earlier save gave another reason). Task 65: and the listed ones
///   next to a confirmed or placed vent (`joinedWithConfirmedVent`). This launch's come first, then
///   those carried from earlier saves, each the most recently seen first, at most
///   `maximumUnshownCandidatesKept`. A vent added by hand can still find them.
public struct HVACCandidateFileContents: Equatable, Sendable {
    public var shown: [HVACCandidate]
    public var unshown: [HVACCandidate]

    public static func make(
        published: [HVACCandidate],
        notStable: [HVACCandidate],
        carriedUnshown: [HVACCandidate],
        rules: HVACCandidateRoomRules?,
        joinedWithConfirmedVent: [HVACCandidate] = [],
        marked: Set<UUID> = []
    ) -> HVACCandidateFileContents {
        let selection = HVACCandidateSelection.select(published, rules: rules, marked: marked)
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
        // Task 65: listed candidates next to a confirmed or placed vent, with that reason.
        for candidate in joinedWithConfirmedVent where !seen.contains(candidate.id) {
            seen.insert(candidate.id)
            var copy = candidate
            copy.setAsideReason = .joinedWithConfirmedVent
            unshown.append(copy)
        }
        for candidate in notStable + carriedUnshown where !seen.contains(candidate.id) {
            seen.insert(candidate.id)
            var copy = candidate
            copy.setAsideReason = candidate.setAsideReason ?? .notSeenEnough
            unshown.append(copy)
        }
        // Times count from a moment of each launch (task b98), so a carried candidate's lastSeen can
        // be larger than this launch's: this launch's come first, then the carried, each newest first.
        // A carried candidate seen again in this launch counts as this launch's.
        let thisLaunch = Set((published + notStable + joinedWithConfirmedVent).map(\.id))
        let ordered = unshown.enumerated()
            .sorted { a, b in
                let aNow = thisLaunch.contains(a.element.id), bNow = thisLaunch.contains(b.element.id)
                if aNow != bNow { return aNow }
                return a.element.lastSeen != b.element.lastSeen ? a.element.lastSeen > b.element.lastSeen : a.offset < b.offset
            }
            .prefix(HVACAnswerLearningConstants.maximumUnshownCandidatesKept)
            .map { entry -> HVACCandidate in
                var copy = entry.element
                copy.status = .seenNotShown
                return copy
            }
        return HVACCandidateFileContents(shown: shown, unshown: ordered)
    }
}
