import Foundation

/// Task b109, fix round 1: what `ProjectStoring.updateRoom` read and what it wrote.
public struct RoomRecordUpdate: Equatable, Sendable {
    public var before: RoomRecord
    public var after: RoomRecord

    public init(before: RoomRecord, after: RoomRecord) {
        self.before = before
        self.after = after
    }

    public var changed: Bool { before != after }

    /// The change applied to `before`, kept to its room: the ID and the project never move.
    static func applying(_ change: (inout RoomRecord) -> Void, to before: RoomRecord) -> RoomRecordUpdate {
        var after = before
        change(&after)
        after.id = before.id
        after.projectID = before.projectID
        return RoomRecordUpdate(before: before, after: after)
    }
}
