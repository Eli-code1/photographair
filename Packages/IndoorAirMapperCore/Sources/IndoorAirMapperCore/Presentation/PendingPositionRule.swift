/// Why a waiting position may not be stored.
public enum PendingPositionRefusal: String, Sendable, CaseIterable {
    /// The position was found while the frame was not verified, so it never had a token.
    case takenWhileNotVerified
    /// The session holds another room by now, or none.
    case otherRoom
    /// A new capture began after the position was found, also of the same room.
    case newScan
    /// The frame is not verified at this moment.
    case frameNotVerified
    /// The frame is verified now, but it was confirmed again after the position was found.
    /// In between, ARKit's map may have moved against the real room.
    case frameInterrupted
}

public enum PendingPositionDecision: Equatable, Sendable {
    case store
    case refuse(PendingPositionRefusal)
}

/// Decides at the moment of saving whether a position that waited in a form is still in the
/// coordinate frame it was found in.
///
/// It may be stored only when the session still holds the same room and the same scan, the frame
/// is verified now, and it has been verified without a break since the position was found. The
/// last condition is the one a plain "is the frame verified" check cannot see: after an
/// interruption the frame is confirmed again and everything looks fine, while the position that
/// waited is where the old frame had it (field finding 2: 1.2 m off, on the floor).
public enum PendingPositionRule {
    public static func decision(for token: FrameGenerationToken?, now: FrameGenerationState) -> PendingPositionDecision {
        guard let token else { return .refuse(.takenWhileNotVerified) }
        // The order is from the largest change to the smallest, so the message names the real cause.
        guard now.roomID == token.roomID else { return .refuse(.otherRoom) }
        guard now.scanGeneration == token.scanGeneration else { return .refuse(.newScan) }
        guard now.isFrameVerified else { return .refuse(.frameNotVerified) }
        guard now.verificationEpoch == token.verificationEpoch else { return .refuse(.frameInterrupted) }
        return .store
    }

    public static func mayStore(_ token: FrameGenerationToken?, now: FrameGenerationState) -> Bool {
        decision(for: token, now: now) == .store
    }

    /// What to tell the user when a position is refused. Every message says that nothing was
    /// saved and what to do next.
    public static func message(for refusal: PendingPositionRefusal) -> String {
        switch refusal {
        case .takenWhileNotVerified, .frameNotVerified:
            return "The iPad's position in the room is not confirmed right now, so this position was not saved. "
                + "Look around slowly at the walls and the floor, then aim and place again."
        case .otherRoom, .newScan:
            return "The room was scanned again after you aimed, so this position was not saved. "
                + "Aim and place again."
        case .frameInterrupted:
            return "The iPad's position in the room was checked again after you aimed, so this position was not saved. "
                + "Aim and place again."
        }
    }
}
