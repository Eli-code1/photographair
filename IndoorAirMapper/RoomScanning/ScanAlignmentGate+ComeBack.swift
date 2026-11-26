import Foundation
import IndoorAirMapperCore

/// Task 110 (the AR review, option B1): the come back puts the frame back within tight limits, from the samples the
/// check took while the pose settled (task 108), and the rest of the check confirms it on fresh views or it is taken
/// back and the check goes on as before. docs/AR-SESSION-RULES.md, "Putting the frame back".
extension ScanAlignmentGate {
    /// Called once, the moment the pose is settled in a come back's check. Returns the correction that was applied,
    /// nil when none was (outside the limits, not needed, too little seen, switched off, not a come back).
    func putComeBackFrameBack(_ attempt: inout FrameVerificationAttempt, geometry: RoomGeometry, scan: ScanAlignmentResult?, roomID: UUID) -> FrameCorrection? {
        guard sessionManager.cameBackFromTheSavedMap(for: roomID), attempt.pendingCorrection == nil else { return nil }
        let estimate = FrameCorrectionEstimator.estimate(samples: attempt.samples, geometry: geometry, scan: scan)
        let decision = ComeBackCorrection.decision(
            estimate: estimate, isComeBack: true, isEnabled: sessionManager.correctsComeBacks, correctionsSoFar: attempt.corrections
        )
        AppLog.record("ar", ComeBackCorrection.recordLine(decision, settleSamples: attempt.samples.count))
        sessionManager.comeBackDecided(decision)
        guard let correction = decision.correction, sessionManager.putFrameBack(correction, forComeBack: true) else { return nil }
        attempt.correctionWasApplied(correction, at: ProcessInfo.processInfo.systemUptime)
        sessionManager.frameVerificationAsks(for: attempt.request(for: ScanAlignmentCheck.evaluate(samples: [], geometry: geometry)))
        return correction
    }

    /// The come back's correction was not confirmed in its time. True when it was taken back and the check goes on as
    /// the check of the frame as it was; false when the session refused the take-back (it is owed, fault 1).
    func takeComeBackCorrectionBack(_ attempt: inout FrameVerificationAttempt, correction: FrameCorrection) -> Bool {
        guard sessionManager.takeFrameCorrectionBack(correction) else { return false }
        attempt.correctionWasTakenBack(at: ProcessInfo.processInfo.systemUptime)
        AppLog.record("ar", "come back correction taken back, not confirmed in \(Int(FrameVerificationRules.timeLimitSeconds)) s; the check goes on as before")
        return true
    }
}
