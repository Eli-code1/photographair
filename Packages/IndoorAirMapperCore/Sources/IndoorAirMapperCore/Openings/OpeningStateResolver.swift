import Foundation

/// Where a door's or window's current state came from.
public enum OpeningStateBasis: String, Codable, Sendable {
    /// Set for this door or window by the user.
    case own
    /// The room form's answer for all doors or all windows.
    case roomWide
    /// The room scan's open or closed door.
    case scan
    /// Nothing is known.
    case none
}

public struct ResolvedOpeningState: Equatable, Sendable {
    public var state: SurfaceOpeningState
    public var basis: OpeningStateBasis

    public init(state: SurfaceOpeningState, basis: OpeningStateBasis) {
        self.state = state
        self.basis = basis
    }
}

/// The current state of one door or window, in this order of precedence:
/// 1. The user's own answer for it. A room-wide answer never silently replaces it: when the room
///    answer changes, the room screen asks whether the doors (or windows) with their own answer
///    change too, and records a change for each one that does.
/// 2. The room-wide answer, when it is not "Not sure".
/// 3. The scan's value: the starting value where the scan has one.
/// 4. Not known.
public enum OpeningStateResolver {
    /// Nil for walls, floors, and plain openings, which have no state (a plain opening is always a passage).
    /// `linkedSurfaceIDs`: ids of the same door or window in an earlier scan (matched by name), whose own
    /// answers still count for it.
    public static func resolveIfApplicable(surface: RoomSurface, room: RoomRecord?, log: OpeningStateLog) -> ResolvedOpeningState? {
        guard surface.kind == .door || surface.kind == .window else { return nil }
        return resolve(surface: surface, room: room, log: log)
    }

    public static func resolve(surface: RoomSurface, room: RoomRecord?, log: OpeningStateLog, linkedSurfaceIDs: [UUID] = []) -> ResolvedOpeningState {
        let isWindow = surface.kind == .window
        let own = log.currentEntry(forAny: ([surface.id] + linkedSurfaceIDs).map(OpeningLogTarget.surface))
        let ownState = own?.newValue.flatMap(SurfaceOpeningState.init(rawValue:))
        let roomWide = room.map { SurfaceOpeningState(isWindow ? $0.windowState : $0.doorState) } ?? .unknown
        if let own, let ownState, own.source == .user {
            return ResolvedOpeningState(state: ownState, basis: .own)
        }
        if roomWide != .unknown {
            return ResolvedOpeningState(state: roomWide, basis: .roomWide)
        }
        if let own, let ownState, own.source == .scan {
            return ResolvedOpeningState(state: ownState, basis: .scan)
        }
        if !isWindow, let isOpen = surface.doorIsOpen {
            return ResolvedOpeningState(state: isOpen ? .open : .closed, basis: .scan)
        }
        return ResolvedOpeningState(state: .unknown, basis: .none)
    }
}
