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
/// 1. "Does not open" set for the window itself: a fixed window stays shut whatever the room answer says.
/// 2. The user's own state for it, unless the room-wide answer was changed after it. The room answer
///    is the quick way ("All doors closed"), so a newer one applies to every door; a room answer that
///    was never logged (a room saved before the log existed) counts as older than any own state.
/// 3. The room-wide answer, when it is not "Not sure".
/// 4. The scan's value: the starting value where the scan has one.
/// 5. Not known.
public enum OpeningStateResolver {
    /// Nil for walls, floors, and plain openings, which have no state (a plain opening is always a passage).
    public static func resolveIfApplicable(surface: RoomSurface, room: RoomRecord?, log: OpeningStateLog) -> ResolvedOpeningState? {
        guard surface.kind == .door || surface.kind == .window else { return nil }
        return resolve(surface: surface, room: room, log: log)
    }

    public static func resolve(surface: RoomSurface, room: RoomRecord?, log: OpeningStateLog) -> ResolvedOpeningState {
        let isWindow = surface.kind == .window
        let own = log.currentEntry(for: .surface(surface.id))
        let ownState = own?.newValue.flatMap(SurfaceOpeningState.init(rawValue:))
        let roomWide = room.map { SurfaceOpeningState(isWindow ? $0.windowState : $0.doorState) } ?? .unknown
        let roomWideSince = log.currentEntry(for: isWindow ? .allWindows : .allDoors)?.occurredAt ?? .distantPast

        if let own, let ownState, own.source == .user {
            if ownState == .doesNotOpen || roomWide == .unknown || own.occurredAt >= roomWideSince {
                return ResolvedOpeningState(state: ownState, basis: .own)
            }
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
