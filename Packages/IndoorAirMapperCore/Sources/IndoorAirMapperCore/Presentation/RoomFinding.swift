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
    /// After this long in all the ways out are offered beside Keep Looking.
    public static let giveUpAfterSeconds: TimeInterval = 180
    /// Task 120 (audit M3): Keep Looking after 180 s gives the search this much more before asking again.
    public static let askAgainAfterSeconds: TimeInterval = giveUpAfterSeconds - askAfterSeconds

    public private(set) var phase: RoomFindingPhase = .lookingAround
    /// When ARKit found the room, in seconds of searching (`RoomFindingClock`).
    public private(set) var foundAfterSeconds: TimeInterval?
    private var keptLooking = false
    /// Task 120: set by Keep Looking after 180 s, when to ask again.
    private var askAgainAt: TimeInterval?

    public init() {}

    /// ARKit has found the room when the iPad knows its place again and the marker on the
    /// origin of the scan came back with the map. Either alone is not enough: a session can
    /// report normal tracking before the anchors of the map are back, and the marker's numbers
    /// mean nothing while the session still looks.
    public static func isMatched(tracking: TrackingCondition, markerSeen: Bool) -> Bool {
        tracking == .normal && markerSeen
    }

    /// One look at the session, `secondsSinceStart` seconds of searching after it was started from the map. Task 120
    /// (audit M3): only time with the app open and the camera running counts (`RoomFindingClock`), and the search is
    /// never final: a match opens placing in any phase, also after 180 s.
    public mutating func observe(secondsSinceStart: TimeInterval, isMatched: Bool) {
        // Review S1: nothing but the phase (and when the room was found) is kept, so a look that changes no phase leaves
        // the value as it was and the screen isn't drawn again.
        guard phase != .found else { return }
        if isMatched {
            phase = .found
            foundAfterSeconds = secondsSinceStart
            return
        }
        switch phase {
        case .found, .notFound:
            // The person answers the question; the search goes on underneath.
            return
        case .notFoundYet:
            if secondsSinceStart >= Self.giveUpAfterSeconds { phase = .notFound }
        case .lookingAround:
            if let askAgainAt {
                if secondsSinceStart >= askAgainAt { phase = .notFound }
            } else if secondsSinceStart >= Self.giveUpAfterSeconds {
                phase = .notFound
            } else if secondsSinceStart >= Self.askAfterSeconds, !keptLooking {
                phase = .notFoundYet
            }
        }
    }

    /// "Keep Looking": back to the calm line, until `giveUpAfterSeconds` the first time, and for
    /// `askAgainAfterSeconds` more after that. `seconds`: the search's seconds at the tap, from the model's last look.
    public mutating func keepLooking(atSeconds seconds: TimeInterval = 0) {
        switch phase {
        case .notFoundYet:
            keptLooking = true
            phase = .lookingAround
        case .notFound:
            keptLooking = true
            askAgainAt = max(seconds, Self.giveUpAfterSeconds) + Self.askAgainAfterSeconds
            phase = .lookingAround
        case .lookingAround, .found:
            return
        }
    }

    /// The one line on the screen, nil once the room was found.
    public var line: String? {
        line(roomName: nil)
    }

    /// Task 120 (audit S10): the calm line names the room, so a person who opened the wrong one can tell.
    public func line(roomName: String?) -> String? {
        switch phase {
        case .lookingAround: return RoomFindingTexts.lookAround(roomName: roomName)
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
        case .notFound: return [.keepLooking, .openReview, .scanAgain]
        }
    }

    /// A small sign that the app is busy, while it still looks.
    public var showsProgress: Bool {
        phase == .lookingAround
    }

    /// Review m10 of task 120: at 180 s the banner is one line, Keep Looking the one prominent button, and the other ways
    /// out (Line Up by Corners among them) smaller below it, with no line of their own. Before, every button is plain.
    public var prominentButton: RoomFindingButton? {
        phase == .notFound ? .keepLooking : nil
    }

    public var smallButtons: [RoomFindingButton] {
        Self.smallButtons(of: buttons)
    }

    /// The buttons below the prominent one, from this screen's own list (`CO2PlacementRules.findingButtons` in CO2 mode).
    public static func smallButtons(of buttons: [RoomFindingButton]) -> [RoomFindingButton] {
        buttons.filter { $0 != .keepLooking }
    }

    /// The corner offer's question shows with its button until 180 s; after that only its button, among the small ones.
    public var asksTheCornerQuestion: Bool {
        phase != .notFound
    }
}

/// Task 120 (audit M3): the seconds the search for the room has really had. A phone call or another app for three
/// minutes used to end the search; now only looks with the app open and the camera running count. The screen looks
/// four times a second; a step between two looks counts at most `longestStepSeconds`, so the first look after the
/// app was suspended (no looks ran meanwhile) doesn't count the time away.
public struct RoomFindingClock: Equatable, Sendable {
    public static let longestStepSeconds: TimeInterval = 1

    public private(set) var seconds: TimeInterval = 0
    private var lastSessionSeconds: TimeInterval?

    public init() {}

    /// One look. `sessionSeconds` is the session's own count since the search started; when it goes back, the search
    /// started again (Find the Room, or Line Up by Corners), and so does this clock.
    @discardableResult
    public mutating func look(sessionSeconds: TimeInterval, cameraRuns: Bool, appIsActive: Bool) -> TimeInterval {
        defer { lastSessionSeconds = sessionSeconds }
        guard let last = lastSessionSeconds, sessionSeconds >= last else {
            seconds = 0
            return seconds
        }
        if cameraRuns, appIsActive {
            seconds += min(sessionSeconds - last, Self.longestStepSeconds)
        }
        return seconds
    }
}

public enum RoomFindingPhase: String, Equatable, Sendable, CaseIterable {
    case lookingAround
    /// 60 s without a match: keep looking, or place in the 3D review.
    case notFoundYet
    /// 180 s without a match: keep looking, the 3D review, or a new scan. Task 120: a match still opens placing.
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
    public static let lookAround = WorldFrameTexts.findingTheRoom + lookAroundEnding
    private static let lookAroundEnding = ". Look around slowly, the way you did when you scanned it."
    /// Task 120 (audit S10): "Finding Bedroom 2. Look around slowly, the way you did when you scanned it."
    public static func lookAround(roomName: String?) -> String {
        let name = roomName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? lookAround : "Finding " + name + lookAroundEnding
    }
    public static let notFoundYet = "The iPad hasn't found this room yet. Keep looking around, or place in Review in 3D instead."
    /// Task 120 (audit M3): the search goes on after 180 s, so the line says "still" and offers Keep Looking.
    public static let notFound = "The iPad still hasn't found this room. Keep looking around, place in Review in 3D, or scan the room again."
    /// Build 78: the same two while placing the CO2 sensor, whose way out is its own sheet.
    public static let sensorNotFoundYet = "The iPad hasn't found this room yet. Keep looking around, or go back and start the reading without a place."
    public static let sensorNotFound = "The iPad still hasn't found this room. Keep looking around, or go back and start the reading without a place."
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
