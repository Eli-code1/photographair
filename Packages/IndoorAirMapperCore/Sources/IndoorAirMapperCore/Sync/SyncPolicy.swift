import Foundation

/// What the iPad knows about its link and its battery when it thinks of sending.
public struct SyncConditions: Equatable, Sendable {
    public var hasKey: Bool
    /// The person agreed to the current version of the policy (`ConsentRule`).
    public var consented: Bool
    public var paused: Bool
    public var onWiFi: Bool
    public var onCellular: Bool
    public var cellularAllowed: Bool
    public var lowDataMode: Bool
    /// 0 to 1; negative when unknown (the simulator, a Mac).
    public var batteryFraction: Double
    public var onPower: Bool
    /// Task 88 (code audit SYNC-7): iOS marks the link as expensive (a phone's Personal Hotspot looks like Wi-Fi).
    public var expensive = false

    public init(hasKey: Bool, consented: Bool, paused: Bool, onWiFi: Bool, onCellular: Bool, cellularAllowed: Bool, lowDataMode: Bool, batteryFraction: Double, onPower: Bool) {
        self.hasKey = hasKey
        self.consented = consented
        self.paused = paused
        self.onWiFi = onWiFi
        self.onCellular = onCellular
        self.cellularAllowed = cellularAllowed
        self.lowDataMode = lowDataMode
        self.batteryFraction = batteryFraction
        self.onPower = onPower
    }
}

/// Why the iPad is not sending right now.
public enum SyncHold: String, Equatable, Sendable {
    case notSetUp, noConsent, paused, noConnection, wiFiOnly, lowDataMode, lowBattery
    /// Task 88 (code audit SYNC-6): a camera screen showed while a run was under way.
    case cameraScreen
}

/// Task 81: when to send, the retry waits, the size of a batch.
public enum SyncPolicy {
    public static let lowBatteryFraction = 0.2
    /// After the first failure one minute, then 5, 15, and an hour for every failure after.
    public static let retryWaitsSeconds: [TimeInterval] = [60, 300, 900, 3600]
    public static let maximumFilesPerBatch = 200
    public static let maximumBytesPerBatch: Int64 = 500_000_000

    /// Nil means send. The first reason that holds wins.
    public static func hold(_ conditions: SyncConditions) -> SyncHold? {
        if !conditions.hasKey { return .notSetUp }
        if !conditions.consented { return .noConsent }
        if conditions.paused { return .paused }
        if !conditions.onWiFi && !conditions.onCellular { return .noConnection }
        if !conditions.onWiFi && !conditions.cellularAllowed { return .wiFiOnly }
        // Task 88 (code audit SYNC-7): a phone's hotspot is the phone's data plan, as cellular is.
        if conditions.onWiFi && conditions.expensive && !conditions.cellularAllowed { return .wiFiOnly }
        if conditions.lowDataMode { return .lowDataMode }
        if conditions.batteryFraction >= 0 && conditions.batteryFraction < lowBatteryFraction && !conditions.onPower { return .lowBattery }
        return nil
    }

    /// Task 88 (code audit SYNC-6): asked before each batch and each file of a run. A camera screen holds it there, so
    /// the scan and placing have the iPad to themselves also when a run was under way as they opened.
    public static func holdDuringARun(_ conditions: SyncConditions, cameraRuns: Bool) -> SyncHold? {
        cameraRuns ? .cameraScreen : hold(conditions)
    }

    /// Task 88 (code audit SYNC-7): every request may use an expensive link only when Use Cellular is on.
    public static func allowsExpensiveNetworkAccess(cellularAllowed: Bool) -> Bool {
        cellularAllowed
    }

    public static func retryWait(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return retryWaitsSeconds[min(failures, retryWaitsSeconds.count) - 1]
    }

    /// Cuts the files into batches of at most 200 files or 500 MB, in the given order. A file
    /// bigger than a batch goes alone.
    public static func batches(_ files: [SyncFile]) -> [[SyncFile]] {
        var result: [[SyncFile]] = []
        var current: [SyncFile] = []
        var currentBytes: Int64 = 0
        for file in files {
            let full = current.count >= maximumFilesPerBatch || (!current.isEmpty && currentBytes + file.bytes > maximumBytesPerBatch)
            if full {
                result.append(current)
                current = []
                currentBytes = 0
            }
            current.append(file)
            currentBytes += file.bytes
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

/// What the Settings status line shows.
public enum SyncStatus: Equatable, Sendable {
    case notSetUp, paused, waitingForWiFi
    /// The person chose not to send (or hasn't answered the current policy).
    case notSending
    case held(SyncHold, filesLeft: Int)
    /// Review of task 99: held before this launch counted the files, or after a run that stopped: the hold's own
    /// line, without a count ("Waiting for a connection").
    case heldUncounted(SyncHold)
    case sending(filesLeft: Int)
    /// Second review of task 99 (M4): sending, or about to, before this run has counted the files: "Sending", no count.
    case sendingUncounted
    case tryingAgain(filesLeft: Int)
    case everythingSent
    /// Task 87: the lab refused the last send (a list, a file, the key). It tries again.
    case labRefused
    /// Task 150: LabKey refused the key itself (a 401, or a 403 the client gives to the key) and took nothing in that
    /// run. Once the lab has taken a file from this iPad, a 403 on files alone is the key's role instead
    /// (`SyncRunReport.keyRefused(stoppedBy:labTookBefore:)`). Rooms, readings and review go on; what waits stays
    /// waiting and goes once LabKey takes requests again.
    case labKeyUnavailable
    /// Task b114: everything that may go went, but pictures wait for a person's check on their room's screen, so it
    /// isn't done (the owner read "Everything sent" while the pictures of a scan waited).
    case picturesWaitForCheck(count: Int)

    /// `lastRefused`: the last run ended with a refusal of the lab. It wins over "Everything sent"
    /// and "trying again soon", never over a hold that names what the person can change.
    ///
    /// `keyRefused` (task 150): the last run's refusal was of the key itself (`SyncRunReport.keyRefused(stoppedBy:labTookBefore:)`). It shows in
    /// place of the lab's other refusals, with the same priority.
    ///
    /// `counted`: this launch has counted the files (`SyncPlan.make` ran). Until then 0 files left means nothing.
    public init(hold: SyncHold?, filesLeft: Int, isSending: Bool, failedBefore: Bool, lastRefused: Bool = false, keyRefused: Bool = false, counted: Bool = true) {
        let lastRefused = lastRefused || keyRefused
        let refusedLine: SyncStatus = keyRefused ? .labKeyUnavailable : .labRefused
        // Task 99 (audit TEST-6): a run that stopped before it counted the files (the key refused at the first request,
        // no connection) leaves 0 files left, and that never reads as "Everything sent".
        let nothingLeft: SyncStatus = lastRefused ? refusedLine : failedBefore ? .tryingAgain(filesLeft: 0) : .everythingSent
        // Review of task 99: under a hold, with nothing counted or after a run that stopped, the hold's own line comes
        // first (it names what the person can change), without a count.
        let notKnown = !lastRefused && (failedBefore || !counted)
        switch hold {
        case .notSetUp: self = .notSetUp
        case .noConsent: self = .notSending
        case .paused: self = .paused
        case .wiFiOnly: self = filesLeft == 0 && !notKnown ? nothingLeft : .waitingForWiFi
        case .some(let reason): self = filesLeft > 0 ? .held(reason, filesLeft: filesLeft) : notKnown ? .heldUncounted(reason) : nothingLeft
        case nil:
            // Second review of task 99 (M4): not counted yet, so no count and never "Everything sent" (a save waits a few
            // seconds for its run); a run that stopped or was refused keeps its own line.
            if isSending { self = counted ? .sending(filesLeft: filesLeft) : .sendingUncounted } else if lastRefused { self = refusedLine } else if filesLeft == 0 { self = !counted && !failedBefore ? .sendingUncounted : nothingLeft } else if failedBefore { self = .tryingAgain(filesLeft: filesLeft) } else { self = .sending(filesLeft: filesLeft) }
        }
    }

    /// Review of task 99: the saved work left at launch says the last run stopped (or was held) before it finished.
    /// Only until this launch has counted the files: from then on, this launch knows.
    public static func lastRunStopped(savedAtLaunch: SyncWorkLeft, counted: Bool) -> Bool {
        !counted && !savedAtLaunch.isEmpty
    }

    /// Task b114: never "Everything sent" while pictures wait for a check (`PictureCheckReminder.total`). Every other
    /// line already says it isn't done, so it stays.
    public func showing(picturesWaiting: Int) -> SyncStatus {
        self == .everythingSent && picturesWaiting > 0 ? .picturesWaitForCheck(count: picturesWaiting) : self
    }
}
