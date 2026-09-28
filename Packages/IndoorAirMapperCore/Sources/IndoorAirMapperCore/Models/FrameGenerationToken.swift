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

    /// Not public: `FrameGenerationState.token(for:)` is the only way to get a token, so none
    /// exists for a position that was found while the frame was not verified.
    init(roomID: UUID, scanGeneration: Int, verificationEpoch: Int) {
        self.roomID = roomID
        self.scanGeneration = scanGeneration
        self.verificationEpoch = verificationEpoch
    }
}

/// What the AR session says about its coordinate frame, kept up to date by `observe`.
///
/// The values can only change through `observe`, which sets the verified state and counts the
/// verification in one step. Set apart, the count could be forgotten, and then a position from
/// before an interruption would pass as if nothing had happened.
public struct FrameGenerationState: Equatable, Sendable {
    /// The room whose frame the session holds, nil when it holds none.
    public private(set) var roomID: UUID?
    /// Goes up with every capture that begins, also of the same room. The session counts it.
    public private(set) var scanGeneration: Int
    /// Goes up every time the frame becomes verified. Only equality of two values means something.
    public private(set) var verificationEpoch: Int
    /// True only while the session runs, holds the frame of `roomID`, and that frame is verified.
    public private(set) var isFrameVerified: Bool

    /// A session that holds no room.
    public init() {
        self.init(roomID: nil, scanGeneration: 0, verificationEpoch: 0, isFrameVerified: false)
    }

    /// For tests. A session without a room is never verified, whatever is passed.
    init(roomID: UUID?, scanGeneration: Int, verificationEpoch: Int, isFrameVerified: Bool) {
        self.roomID = roomID
        self.scanGeneration = scanGeneration
        self.verificationEpoch = verificationEpoch
        self.isFrameVerified = isFrameVerified && roomID != nil
    }

    /// Takes over what the session says now. Call it whenever one of the three values may have
    /// changed. Calling it again with the same values changes nothing.
    ///
    /// The verification is counted when the frame becomes verified, which is the one moment that
    /// ends every kind of interruption. Counting the interruptions themselves would need every
    /// one of their causes to report in. A verified frame of another room or another scan counts
    /// as a new verification too, also when the moment in between was never reported.
    public mutating func observe(roomID: UUID?, scanGeneration: Int, isFrameVerified: Bool) {
        let isVerifiedNow = isFrameVerified && roomID != nil
        let isAnotherFrame = roomID != self.roomID || scanGeneration != self.scanGeneration
        if isVerifiedNow, !self.isFrameVerified || isAnotherFrame {
            // Wrapping, because a counter that stopped at its largest value would from then on
            // give every position the same number.
            verificationEpoch &+= 1
        }
        self.roomID = roomID
        self.scanGeneration = scanGeneration
        self.isFrameVerified = isVerifiedNow
    }

    /// The token for a position found right now on the screen of `roomID`. Nil while the frame is
    /// not verified or the session holds another room: a position found then is in an unknown
    /// frame from the start, and no later check can make it good.
    public func token(for roomID: UUID) -> FrameGenerationToken? {
        guard isFrameVerified, self.roomID == roomID else { return nil }
        return FrameGenerationToken(roomID: roomID, scanGeneration: scanGeneration, verificationEpoch: verificationEpoch)
    }
}
