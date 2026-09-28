import Foundation

/// Says which coordinate frame a position was found in: the room, the scan of that room, and the
/// verification of the frame that was in force at that moment.
///
/// ARKit gives no identity to a coordinate frame. After the camera was off, after the app was in
/// the background, or after a new scan, positions look exactly like before but mean another place
/// in the real room. A position that waits (in a form, until the user taps Save) therefore keeps
/// this token, and is compared with the session again at the moment it is stored.
///
/// A token lives in memory only, next to the waiting position. It is never written to a file,
/// because its numbers mean nothing after the app is started again.
public struct FrameGenerationToken: Equatable, Hashable, Sendable {
    public let roomID: UUID
    /// Goes up with every capture that begins, also of the same room.
    public let scanGeneration: Int
    /// Goes up every time the frame is confirmed against the real room.
    public let verificationEpoch: Int

    public init(roomID: UUID, scanGeneration: Int, verificationEpoch: Int) {
        self.roomID = roomID
        self.scanGeneration = scanGeneration
        self.verificationEpoch = verificationEpoch
    }
}

/// What the AR session says about its coordinate frame at one moment.
public struct FrameGenerationState: Equatable, Sendable {
    /// The room whose frame the session holds, nil when it holds none.
    public var roomID: UUID?
    public var scanGeneration: Int
    public var verificationEpoch: Int
    /// True only while the session runs, holds the frame of `roomID`, and that frame is verified.
    public var isFrameVerified: Bool

    public init(roomID: UUID?, scanGeneration: Int, verificationEpoch: Int, isFrameVerified: Bool) {
        self.roomID = roomID
        self.scanGeneration = scanGeneration
        self.verificationEpoch = verificationEpoch
        self.isFrameVerified = isFrameVerified
    }

    /// The token for a position found right now on the screen of `roomID`. Nil while the frame is
    /// not verified or the session holds another room: a position found then is in an unknown
    /// frame from the start, and no later check can make it good.
    public func token(for roomID: UUID) -> FrameGenerationToken? {
        guard isFrameVerified, self.roomID == roomID else { return nil }
        return FrameGenerationToken(roomID: roomID, scanGeneration: scanGeneration, verificationEpoch: verificationEpoch)
    }
}

/// Counts the verifications of the frame, so that "verified now" can be told apart from
/// "verified the whole time".
public enum FrameVerificationEpoch {
    /// The epoch after the verified state went from `wasVerified` to `isVerified`. It goes up when
    /// the frame becomes verified, which is the one moment that ends every kind of interruption.
    /// Counting the interruptions themselves would need every one of their causes to report in.
    public static func next(after epoch: Int, wasVerified: Bool, isVerified: Bool) -> Int {
        guard !wasVerified, isVerified, epoch < .max else { return epoch }
        return epoch + 1
    }
}
