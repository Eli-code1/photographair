import Foundation

/// Task 139 (store recheck, pass 14): which room shows when the scan flow closes. "Scan as New Room" makes a new room
/// and the flow scans that one, but the room screen under the flow was bound to the room it was opened for, so closing
/// the flow landed on the old room and the new scan could look lost. The flow now says which room it ended in, and the
/// room screen under it is swapped for that room's screen in place, so Back still leads to the project.
public enum ScanFlowLanding {
    /// The room to show: the room the scan went into, unless the flow made that room for a scan that captured nothing
    /// and removed it again (`ScanRules.UnsavedScanRoom.removeTheNewRoom`); then the room the flow was opened for.
    public static func roomToShow(openedFor: UUID, scanned: UUID, newRoomWasRemoved: Bool) -> UUID {
        guard scanned != openedFor, !newRoomWasRemoved else { return openedFor }
        return scanned
    }

    /// The same, from what the end of a scan that saved nothing did with the room (nil when the scan saved).
    public static func roomToShow(openedFor: UUID, scanned: UUID, unsavedScanOutcome: ScanRules.UnsavedScanRoom?) -> UUID {
        roomToShow(openedFor: openedFor, scanned: scanned, newRoomWasRemoved: unsavedScanOutcome == .removeTheNewRoom)
    }

    /// One screen of the navigation path, as far as this rule needs to know it.
    public enum Step: Equatable, Sendable {
        case project(UUID)
        case room(UUID, UUID)
        case other
    }

    /// The path after the flow closed: the last screen of the room `from` shows `room` instead, where it stood. Nothing
    /// changes when the scan stayed on its room or the path has no screen of that room.
    public static func path(_ path: [Step], landingOn room: UUID, from opened: UUID) -> [Step] {
        guard room != opened,
              let index = path.lastIndex(where: { if case .room(_, opened) = $0 { return true } else { return false } }),
              case .room(let project, _) = path[index] else { return path }
        var result = path
        result[index] = .room(project, room)
        return result
    }
}
