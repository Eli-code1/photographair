import Foundation

/// Task 53: coming back to a room on a later visit.
///
/// The session is started from the world map that was saved with the scan
/// (`ARWorldTrackingConfiguration.initialWorldMap`). Apple: the session then starts in the
/// limited (relocalizing) state "while ARKit attempts to reconcile the recorded world map with
/// the current environment", and the state becomes normal when "the current world coordinate
/// system and anchors match those from the recorded world map". When it cannot, "the session
/// remains in the relocalizing state indefinitely", and Apple asks to "offer the user a way out".
///
/// This is the part before ARKit has found the room: what the screen says, and when it offers
/// the way out. Once the room is found, the frame of the scan is held by the marker and
/// confirmed by the position check exactly as after a scan (`WorldFrameStateMachine`,
/// `.cameBackFromTheSavedMap`). Nothing is placed before that.
public struct RoomFinding: Equatable, Sendable {
    /// After this long the user is asked whether to keep looking.
    public static let askAfterSeconds: TimeInterval = 60
    /// After this long in all only the ways out are offered.
    public static let giveUpAfterSeconds: TimeInterval = 180

    public private(set) var phase: RoomFindingPhase = .lookingAround
    /// When ARKit found the room, in seconds since the session was started from the map.
    public private(set) var foundAfterSeconds: TimeInterval?
    private var keptLooking = false

    public init() {}

    /// ARKit has found the room when the iPad knows its place again and the marker on the
    /// origin of the scan came back with the map. Either alone is not enough: a session can
    /// report normal tracking before the anchors of the map are back, and the marker's numbers
    /// mean nothing while the session still looks.
    public static func isMatched(tracking: TrackingCondition, markerSeen: Bool) -> Bool {
        tracking == .normal && markerSeen
    }

    /// One look at the session, `secondsSinceStart` after it was started from the map.
    public mutating func observe(secondsSinceStart: TimeInterval, isMatched: Bool) {
        switch phase {
        case .found, .notFound:
            // Both are final for this visit.
            return
        case .lookingAround, .notFoundYet:
            break
        }
        if isMatched {
            phase = .found
            foundAfterSeconds = secondsSinceStart
            return
        }
        if secondsSinceStart >= Self.giveUpAfterSeconds {
            phase = .notFound
        } else if secondsSinceStart >= Self.askAfterSeconds, !keptLooking {
            phase = .notFoundYet
        }
    }

    /// "Keep Looking": back to the calm line until `giveUpAfterSeconds`.
    public mutating func keepLooking() {
        guard phase == .notFoundYet else { return }
        keptLooking = true
        phase = .lookingAround
    }

    /// The one line on the screen, nil once the room was found.
    public var line: String? {
        switch phase {
        case .lookingAround: return RoomFindingTexts.lookAround
        case .notFoundYet: return RoomFindingTexts.notFoundYet
        case .notFound: return RoomFindingTexts.notFound
        case .found: return nil
        }
    }

    public var kind: MessageKind? {
        switch phase {
        case .lookingAround: return AppMessage.annotateFindingTheRoom.kind
        case .notFoundYet: return AppMessage.annotateRoomNotFoundYet.kind
        case .notFound: return AppMessage.annotateRoomNotFound.kind
        case .found: return nil
        }
    }

    public var buttons: [RoomFindingButton] {
        switch phase {
        case .lookingAround, .found: return []
        case .notFoundYet: return [.keepLooking, .openReview]
        case .notFound: return [.openReview, .scanAgain]
        }
    }

    /// A small sign that the app is busy, while it still looks.
    public var showsProgress: Bool {
        phase == .lookingAround
    }
}

public enum RoomFindingPhase: String, Equatable, Sendable, CaseIterable {
    case lookingAround
    /// 60 s without a match: keep looking, or place in the 3D review.
    case notFoundYet
    /// 180 s without a match: the 3D review, or a new scan.
    case notFound
    /// ARKit matched the map. The checks of the frame take it from here.
    case found
}

public enum RoomFindingButton: String, Equatable, Sendable, CaseIterable {
    case keepLooking, openReview, scanAgain
    /// Build 78: placing the CO2 sensor, back to its sheet.
    case backToTheReading

    public var title: String {
        switch self {
        case .keepLooking: return "Keep Looking"
        case .openReview: return AnnotateFramePresentation.openReviewTitle
        case .scanAgain: return "Scan Again"
        case .backToTheReading: return "Back to the Reading"
        }
    }
}

public enum RoomFindingTexts {
    /// Task 80: the status first, then what to do. Without looking around ARKit does not match
    /// its map (measured: 30 s in "relocalizing" with a still iPad).
    public static let lookAround = WorldFrameTexts.findingTheRoom + ". Look around slowly, the way you did when you scanned it."
    public static let notFoundYet = "The iPad hasn't found this room yet. Keep looking around, or place in Review in 3D instead."
    public static let notFound = "The iPad couldn't find this room. Place in Review in 3D, or scan the room again."
    /// Build 78: the same two while placing the CO2 sensor, whose way out is its own sheet.
    public static let sensorNotFoundYet = "The iPad hasn't found this room yet. Keep looking around, or go back and start the reading without a place."
    public static let sensorNotFound = "The iPad couldn't find this room. Go back and start the reading without a place."
}

/// Where a visit that came back to a room stands, for the screen and the flight recorder.
public enum RoomComeBackStep: String, Equatable, Sendable {
    /// ARKit looks for the room in its saved map.
    case findingTheRoom
    /// The room was not found in time.
    case roomNotFound
    /// Found: the origin is being put onto the marker, and the marker must settle.
    case holdingTheMarker
    /// The marker holds the frame. The position check compares the real room with the room model.
    case checkingThePosition
    case placingOpen
    /// The position check rejected the place three times: placing is over for this visit.
    case placingClosed

    public static func of(finding: RoomFindingPhase, frameState: WorldFrameState, isVerifyingFrame: Bool, hasGivenUp: Bool) -> RoomComeBackStep {
        switch finding {
        case .lookingAround, .notFoundYet: return .findingTheRoom
        case .notFound: return .roomNotFound
        case .found: break
        }
        if hasGivenUp { return .placingClosed }
        if isVerifyingFrame { return .checkingThePosition }
        switch frameState {
        case .held: return .placingOpen
        case .restoring, .notEstablished, .lost: return .holdingTheMarker
        case .unverified: return .checkingThePosition
        }
    }
}
