import Foundation

/// Task b85a, fix round 1: the engine's decisions about the off time, as one pure rule. The engine
/// keeps this state with the answer (the same defaults), writes it before the answer, and asks it
/// whether the gate may open.
///
/// | Decision | Rule |
/// |---|---|
/// | the first launch of this build | decided once, from the answer saved at that launch, in a build with a key: "no" then owes a walk that marks everything (`migrationOwedSince`), until it has marked |
/// | turning sending on after a "no" | owes a walk over every room from the first "no" not walked yet (`walkOwedSince`) |
/// | a walk done | only when every mark and the log cut were written; a "no" during the walk keeps it owed |
/// | a walk failed | nothing changes: still owed, the gate stays shut |
/// | the gate | open only for a "yes" to this policy, with no walk owed and none running |
public struct SyncOffState: Equatable, Sendable {
    /// How many off times the log rule remembers (`logWindows`): more than the flight recorder's 8 files.
    public static let logWindowsKept = 20

    /// The first launch of this build has looked at the answer (a build with a key).
    public var migrationDecided: Bool
    /// The answer at that launch was "no", given then; the walk that marks everything is owed.
    public var migrationOwedSince: Date?
    /// Sending was turned on after a "no" given then; the walk over every room is owed.
    public var walkOwedSince: Date?
    /// The off times already walked, from the "no" to the walk: a log file written to in one of them
    /// never goes whole or from its start, even when the log record is lost (`SyncLogs.plan`).
    public var logWindows: [DateInterval]
    /// Task 88 (code audit H2): when sending went off, kept on its own. A second "no" (each new policy asks again)
    /// keeps it, and a "yes" moves it to `walkOwedSince`, so the walk starts at the first "no".
    public var offSince: Date?

    public init(migrationDecided: Bool = false, migrationOwedSince: Date? = nil, walkOwedSince: Date? = nil, logWindows: [DateInterval] = [],
                offSince: Date? = nil) {
        self.migrationDecided = migrationDecided
        self.migrationOwedSince = migrationOwedSince
        self.walkOwedSince = walkOwedSince
        self.logWindows = logWindows
        self.offSince = offSince
    }

    /// A walk is owed: nothing goes until it has run.
    public var walkOwed: Bool { migrationOwedSince != nil || walkOwedSince != nil }

    /// Every launch: the first one of this build (with a key) decides the migration from its answer, once.
    public mutating func launched(consent: ConsentRecord?, hasKey: Bool) {
        guard hasKey, !migrationDecided else { return }
        migrationDecided = true
        if SyncOffMarks.sendingIsOff(consent, hasKey: hasKey) { migrationOwedSince = consent?.answeredAt }
    }

    /// The person answered. A "yes" right after a "no" owes the walk from the earliest "no" not walked yet.
    /// Task 88 (code audit H2): a "no" keeps when sending first went off (`offSince`), also through a second "no".
    public mutating func answered(previous: ConsentRecord?, now: ConsentRecord, hasKey: Bool) {
        guard hasKey else { return }
        if now.choice == .declined {
            if offSince == nil {
                offSince = previous?.choice == .declined ? min(previous!.answeredAt, now.answeredAt) : now.answeredAt
            }
            return
        }
        guard now.choice == .agreed, let previous, previous.choice == .declined else { return }
        let start = min(offSince ?? previous.answeredAt, previous.answeredAt)
        walkOwedSince = min(walkOwedSince ?? start, start)
        offSince = nil
    }

    /// The first launch's walk wrote every mark.
    public mutating func migrationMarked() {
        migrationOwedSince = nil
    }

    /// The walk from `since` wrote every mark and cut the logs, at `date`. When the answer changed while
    /// it ran, it stays owed and runs again from the same "no".
    public mutating func walkMarked(since: Date, at date: Date, answerChangedDuring: Bool) {
        logWindows.append(DateInterval(start: since, end: max(since, date)))
        if logWindows.count > Self.logWindowsKept { logWindows.removeFirst(logWindows.count - Self.logWindowsKept) }
        if !answerChangedDuring, walkOwedSince == since { walkOwedSince = nil }
    }

    /// The gate may open: a "yes" to this policy, no walk owed, none running.
    public func gateMayOpen(consent: ConsentRecord?, policyVersion: Int, walkRunning: Bool) -> Bool {
        ConsentRule.allowsSending(consent, policyVersion: policyVersion) && !walkOwed && !walkRunning
    }
}
