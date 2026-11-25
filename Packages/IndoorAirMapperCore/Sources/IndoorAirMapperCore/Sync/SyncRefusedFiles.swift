import Foundation

/// Task 88 (code audit SYNC-8): one file the lab kept refusing (a 400 for a name it dislikes, a 409, a 413 for a file over
/// its limit, a 507) stopped the walk at that file in every run. Projects go oldest first, so one bad file in an old room
/// held every newer room back for good, and the file went up whole again every hour. Now a refused file is set aside for
/// the launch, the walk goes on with the room's other files, its rows and the next rooms, and that one file waits
/// longer after each refusal (15 minutes, an hour, 6 hours, then a day).
public struct SyncRefusedFiles: Equatable, Sendable {
    public static let waitsSeconds: [TimeInterval] = [15 * 60, 3_600, 6 * 3_600, 24 * 3_600]

    private var refusals: [String: (count: Int, last: Date)] = [:]

    public init() {}

    public static func == (lhs: SyncRefusedFiles, rhs: SyncRefusedFiles) -> Bool {
        lhs.refusals.mapValues(\.count) == rhs.refusals.mapValues(\.count)
            && lhs.refusals.mapValues(\.last) == rhs.refusals.mapValues(\.last)
    }

    /// Only the lab refusing the file sets it aside; a refused key or a lost link still stops the run.
    public static func setsAside(_ error: Error) -> Bool {
        if case LabKeyError.refused = error { return true }
        return false
    }

    public mutating func refused(_ labKeyPath: String, at date: Date) {
        let count = (refusals[labKeyPath]?.count ?? 0) + 1
        refusals[labKeyPath] = (count, date)
    }

    public mutating func delivered(_ labKeyPath: String) {
        refusals[labKeyPath] = nil
    }

    /// The file may go again now.
    public func triesAgain(_ labKeyPath: String, now: Date) -> Bool {
        guard let refusal = refusals[labKeyPath] else { return true }
        let wait = Self.waitsSeconds[min(refusal.count, Self.waitsSeconds.count) - 1]
        return now.timeIntervalSince(refusal.last) >= wait
    }
}
