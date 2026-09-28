import Foundation

/// May a position taken earlier be stored now? A position (or a photo's camera pose) is stored
/// only when the frame is verified now AND the verified state has not changed since the user
/// aimed: "verified, lost, verified again" in between means the position may belong to a frame
/// that is gone. `verifiedChanges` counts every change of the verified state.
///
/// Stand-in until the frame generation token (`PendingPositionRule`) reaches this branch; then
/// the frame source calls that rule instead.
public enum FrameStoreRule {
    public static let changedSinceAimMessage = "The iPad lost its position in the room after you aimed, so this position may be wrong. Nothing was saved. Aim again."
    public static let notVerifiedMessage = "The iPad's position in the room is not confirmed right now. Nothing was saved."

    /// `takenAt` is the change count when the user aimed, nil when the frame was not verified then.
    /// Returns the text to show, nil when storing is allowed.
    public static func refusal(takenAt: Int?, verifiedChanges: Int, isVerifiedNow: Bool, frameMessage: String?) -> String? {
        guard isVerifiedNow else {
            return frameMessage.map { $0 + "\n\nNothing was saved." } ?? notVerifiedMessage
        }
        guard let takenAt, takenAt == verifiedChanges else { return changedSinceAimMessage }
        return nil
    }
}
