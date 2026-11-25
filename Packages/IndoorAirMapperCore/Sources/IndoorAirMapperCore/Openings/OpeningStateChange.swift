import Foundation

/// Audit REV-17: a door's or window's new state, as the entry to append to the change log as it is stored now. The
/// "from" is the state that log gives; nothing is recorded when the state already is the new one, so two quick taps
/// on the same choice record one change, and a second choice right after the first records the right "from".
public enum OpeningStateChange {
    public static func entries(setting surface: RoomSurface, named name: String, to state: SurfaceOpeningState, room: RoomRecord?,
                               log: OpeningStateLog, at date: Date) -> [OpeningStateLogEntry] {
        let current = OpeningStateResolver.resolve(surface: surface, room: room, log: log).state
        guard current != state else { return [] }
        return [OpeningStateLogEntry.change(
            target: .surface(surface.id), targetName: name, surfaceKind: surface.kind,
            from: current.rawValue, to: state.rawValue, occurredAt: date, recordedAt: date, source: .user
        )]
    }
}
