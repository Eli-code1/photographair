import Foundation
import IndoorAirMapperCore

/// Task 110 (the AR review, option B1): the come back puts the frame back within tight limits, from the samples the
/// check took while the pose settled (task 108), and the rest of the check confirms it on fresh views or it is taken
/// back and the check goes on as before. docs/AR-SESSION-RULES.md, "Putting the frame back".
extension ScanAlignmentGate {
    /// Called once, the moment the pose is settled in a come back's check. Returns the correction that was applied,
    /// nil when none was (outside the limits, not needed, too little seen, switched off, not a come back, the check
    /// passes without it, or the session refused to move the origin).
    ///
    /// Review of task 110: `passesWithoutIt` is whether the check passes now without a correction
    /// (`ComeBackCorrection.checkPassesNow`). Only a small correction (at most 5 cm and 1 degree) is skipped then;
    /// accuracy of the placed positions wins over speed. The line and the measures say "applied" only once the origin
    /// really moved.
    func putComeBackFrameBack(
        _ attempt: inout FrameVerificationAttempt, geometry: RoomGeometry, scan: ScanAlignmentResult?, roomID: UUID, passesWithoutIt: Bool
    ) -> FrameCorrection? {
        guard sessionManager.cameBackFromTheSavedMap(for: roomID), attempt.pendingCorrection == nil else { return nil }
        let estimate = FrameCorrectionEstimator.estimate(samples: attempt.samples, geometry: geometry, scan: scan)
        var decision = ComeBackCorrection.decision(
            estimate: estimate, isComeBack: true, isEnabled: sessionManager.correctsComeBacks, correctionsSoFar: attempt.corrections,
            checkPassesWithoutIt: passesWithoutIt
        )
        let settleSamples = attempt.samples.count
        if let correction = decision.correction {
            decision = ComeBackCorrection.decision(decision, afterTheOriginMoved: sessionManager.putFrameBack(correction, forComeBack: true))
        }
        AppLog.record("ar", ComeBackCorrection.recordLine(decision, settleSamples: settleSamples))
        sessionManager.comeBackDecided(decision)
        guard let correction = decision.correction else { return nil }
        // Task 114: the samples after the correction's own move of the origin are no restart.
        attempt.correctionWasApplied(correction, at: ProcessInfo.processInfo.systemUptime, stamp: sessionManager.frameStamp)
        sessionManager.frameVerificationAsks(for: .toLookAround)
        return correction
    }

    /// The come back's correction was not confirmed in its time. True when it was taken back and the check goes on as
    /// the check of the frame as it was; false when the session refused the take-back (it is owed, fault 1).
    func takeComeBackCorrectionBack(_ attempt: inout FrameVerificationAttempt, correction: FrameCorrection, generation: Int) -> Bool {
        guard sessionManager.takeFrameCorrectionBack(correction, madeInGeneration: generation) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        // Second review minor 2: how long the confirmation ran, and what restarts gave back.
        let line = ComeBackCorrection.takenBackLine(
            secondsSinceTheCorrection: attempt.correctionAppliedAt.map { now - $0 } ?? FrameVerificationRules.timeLimitSeconds,
            givenBack: attempt.timeGivenBack
        )
        attempt.correctionWasTakenBack(at: now)
        AppLog.record("ar", line)
        return true
    }
}
