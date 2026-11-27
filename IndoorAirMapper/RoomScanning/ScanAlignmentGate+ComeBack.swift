import Foundation
import IndoorAirMapperCore

/// Task 110 (the AR review, option B1): the come back puts the frame back within tight limits, from the samples the
/// check took while the pose settled (task 108), and the rest of the check confirms it on fresh views or it is taken
/// back and the check goes on as before. docs/AR-SESSION-RULES.md, "Putting the frame back".
extension ScanAlignmentGate {
    /// Task 118 (the alignment audits): one look's estimate (`FrameVerificationAttempt.estimateTheOffset`), in any check
    /// of a visit. A strong estimate is applied and kept unless the samples after it disagree; a weak one is not applied,
    /// so nothing waits for a confirming view. The recorder gets one line per kind of decision, not one per look, and the
    /// line says "applied" only once the origin really moved. Returns the correction that was applied.
    func applyTheEstimate(
        _ proposal: ComeBackCorrection.Proposal, to attempt: inout FrameVerificationAttempt, roomID: UUID, saidTheDecision: inout String?
    ) -> (correction: FrameCorrection, evidence: ComeBackCorrection.Evidence?)? {
        var decision = proposal.decision
        if let correction = decision.correction {
            decision = ComeBackCorrection.decision(decision, afterTheOriginMoved: sessionManager.putFrameBack(correction, forComeBack: true))
        }
        // Review S3: only a strong correction within the limits that the session refused holds a pass back; it is tried
        // again on the next look.
        attempt.estimateSays(strongAndOff: proposal.keptOnItsOwnEvidence && decision.correction == nil)
        let kind: String
        switch decision {
        case .apply: kind = "applied"
        case .none(let reason, _): kind = reason.rawValue
        }
        if kind != saidTheDecision {
            saidTheDecision = kind
            AppLog.record("ar", ComeBackCorrection.recordLine(decision, settleSamples: attempt.samples.count, evidence: proposal.evidence))
        }
        if sessionManager.cameBackFromTheSavedMap(for: roomID) {
            sessionManager.comeBackDecided(decision)
        }
        guard let correction = decision.correction else { return nil }
        // Task 114: the samples after the correction's own move of the origin are no restart.
        attempt.correctionWasApplied(
            correction, at: ProcessInfo.processInfo.systemUptime, stamp: sessionManager.frameStamp,
            keptOnItsOwnEvidence: proposal.keptOnItsOwnEvidence
        )
        sessionManager.frameVerificationAsks(for: .toLookAround)
        return (correction, proposal.evidence)
    }

    /// The come back's correction was not confirmed in its time. True when it was taken back and the check goes on as
    /// the check of the frame as it was; false when the session refused the take-back (it is owed, fault 1).
    ///
    /// Task 118: `why` is the line when the samples disagreed with a strong correction; otherwise the line says how long
    /// the confirmation ran and, for weak `evidence`, what it lacked.
    func takeComeBackCorrectionBack(
        _ attempt: inout FrameVerificationAttempt, correction: FrameCorrection, generation: Int, why: String? = nil,
        evidence: ComeBackCorrection.Evidence? = nil
    ) -> Bool {
        guard sessionManager.takeFrameCorrectionBack(correction, madeInGeneration: generation) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        // Second review minor 2: how long the confirmation ran, and what restarts gave back.
        let line = why ?? ComeBackCorrection.takenBackLine(
            secondsSinceTheCorrection: attempt.correctionAppliedAt.map { now - $0 } ?? FrameVerificationRules.timeLimitSeconds,
            givenBack: attempt.timeGivenBack, evidence: evidence
        )
        attempt.correctionWasTakenBack(at: now)
        AppLog.record("ar", line)
        return true
    }
}
