import Foundation

/// What the Settings screen "What the app learned from your answers" shows (Task 33). Counts
/// and words only, never a number of points.
public struct HVACAnswerSummary: Equatable, Sendable {
    public struct Count: Equatable, Sendable {
        public var title: String
        public var count: Int
    }

    public struct Row: Equatable, Sendable {
        /// "on the floor", "smaller than 15 cm", ...
        public var place: String
        /// "5 answers, 4 vents"
        public var answersText: String
        /// "Makes it more likely", "Makes it less likely", "No effect yet, 2 answers", ...
        public var effect: String
    }

    /// Confirmed, rejected, added by hand, of the answers that count.
    public var counts: [Count]
    public var rows: [Row]
    /// Vents added by hand that the app had seen but not offered, by reason.
    public var missed: [Count]
    /// Vents added by hand the detection never saw.
    public var neverSeenCount: Int
    /// Every entry in the file, also those from before "Forget".
    public var totalInFile: Int
    /// Rejections the user took back with "Bring Back". They count as no answer.
    public var takenBackCount: Int
    /// Task 33b: answers taken over from before the answers file existed.
    public var takenOverCount: Int
    public var countsFrom: Date?

    public init(log: HVACAnswerLog) {
        let counted = log.effectiveEntries
        let model = HVACAnswerModel(log: log)
        counts = [HVACAnswerOutcome.confirmed, .rejected, .addedByHand].map { outcome in
            Count(title: HVACAnswerText.count(outcome), count: counted.filter { $0.outcome == outcome }.count)
        }
        rows = model.table.map { summary in
            Row(
                place: HVACAnswerText.place(summary.value),
                answersText: "\(summary.answers) \(summary.answers == 1 ? "answer" : "answers"), \(summary.vents) \(summary.vents == 1 ? "vent" : "vents")",
                effect: HVACAnswerText.effect(summary, modelIsActive: model.answerCount)
            )
        }
        let handAdded = counted.filter { $0.outcome == .addedByHand }
        missed = HVACAnswerHiddenReason.allCases.filter { $0 != .neverSeen }.compactMap { reason in
            let count = handAdded.filter { $0.hiddenReason == reason }.count
            return count > 0 ? Count(title: HVACAnswerText.hiddenReason(reason), count: count) : nil
        }
        neverSeenCount = handAdded.filter { $0.hiddenReason == .neverSeen }.count
        totalInFile = log.entries.count
        takenBackCount = log.takenBackCount
        takenOverCount = log.takenOverCount ?? 0
        countsFrom = log.countsFrom
    }
}
