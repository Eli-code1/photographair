import Foundation

/// Task b110, ruling 2. The owner, 2026-11-18: "when I click on it, it has to look through the pictures. If you can do
/// that beforehand, that would be very helpful." When the iPad looks through new pictures ahead of time, in the
/// background. The looking itself is `PictureReview.lookAhead`; the app only runs it when this rule says so.
///
/// The look ahead only fills in what the people check and the text check found (`SyncPeopleBook.verdicts`,
/// `textBoxCounts`). It never makes a decision, so it can't let a picture go to the lab: a person still looks at every
/// picture on Check Pictures and taps Done (docs/SYNC.md, the UW approval rests on this).
public enum PicturePrecheckRule {
    /// The moments a pass starts: new pictures are saved while a camera screen shows (the scan, placing), so the
    /// camera stopping is when they're there; the app opening (or coming back) catches pictures from before.
    ///
    /// Task 88 (the owner, build 96: "before you click review pictures the tool should be READY!"): `someoneWaits` is a
    /// place that opens Review Pictures showing while some of its pictures have no answer yet; `peopleModelLoaded` is
    /// the people model's first load ending (90 seconds after an install on the owner's iPad), so every waiting picture
    /// gets its check at once.
    public enum Moment: String, CaseIterable, Sendable {
        case appOpened, appCameBack, cameraStopped, someoneWaits, peopleModelLoaded
    }

    /// `ProcessInfo.ThermalState`, in the package's words.
    public enum Heat: Sendable {
        case nominal, fair, serious, critical
    }

    /// The pass itself (listing, hashing, the book). Task 88: `.utility`, no longer the lowest priority there is: the
    /// places that open Review Pictures wait for it now, and at `.background` a pass never ended in 3 minutes on the Mac
    /// Studio's busy simulator. The camera, Low Power Mode and heat gates keep it from the scan.
    public static let priority: TaskPriority = .utility
    /// Fix round 1 (review M1, tried and measured): the Vision requests at `.background` never finished on the Mac
    /// Studio's busy simulator (no pass ended in 3 minutes), so they run at `.utility`, as on Check Pictures. The camera,
    /// Low Power Mode and heat gates keep them away from the scan.
    public static let visionPriority: TaskPriority = .utility

    /// Fix round 1 (review I1): a return to the front this soon after a pass started is the same moment (a launch
    /// brings both "opened" and "came back").
    public static let sameMomentSeconds: Double = 10

    /// One pass at a time; a return to the front right after a pass started starts none. A moment that comes during a
    /// pass may ask for one more pass after it (`runsAgain`).
    public static func startsAPass(at moment: Moment, passRuns: Bool, secondsSinceLastStart: Double?) -> Bool {
        guard !passRuns else { return false }
        if moment == .appCameBack, let seconds = secondsSinceLastStart, seconds < sameMomentSeconds { return false }
        return true
    }

    /// The moments that came while a pass ran. Only a camera screen closing can bring pictures the pass may already be
    /// past; the app opening or coming back adds none, so it asks for nothing more.
    /// Task 88: someone waiting asks for one more too, since the pass may have stopped (Low Power Mode) just before.
    public static func runsAgain(momentsDuringThePass: Set<Moment>) -> Bool {
        momentsDuringThePass.contains(.cameraStopped) || momentsDuringThePass.contains(.someoneWaits)
    }

    /// Review A: the next room of a pass, from the rooms people wait for now (asked before each room, so one asked for
    /// during the pass comes next), then the rest in their order.
    public static func nextRoom(left: [URL], waitedFor: [URL]) -> URL? {
        order(left, waitedFor: waitedFor).first
    }

    /// Review A: the longest a pass waits for the people model's first load, the same as a check waits. Task 102 (Eli,
    /// build 97: "It should check, not do a timeout until it's open"): after it the pictures are still being checked,
    /// never "couldn't check"; the pass leaves them for the next one, which starts when the model is there. Only a model
    /// the iPad gave up on counts as unavailable (`peopleModelGaveUp`).
    public static let longestModelWaitSeconds: Double = 120

    /// Task 102, review must-fix 1: after the longest wait the look ahead's checks answer at once that the model is missing
    /// (so a pass doesn't wait 120 s on every picture). A check from Review Pictures itself never does: it waits for the
    /// model, and the screen's own 5 seconds free the grid.
    public static func answersAtOnceThatTheModelIsMissing(waitedTooLong: Bool, forReviewPictures: Bool) -> Bool {
        waitedTooLong && !forReviewPictures
    }

    /// Task 88: the rooms someone waits for first, in the order asked, then the others in their own order.
    public static func order(_ rooms: [URL], waitedFor: [URL]) -> [URL] {
        let waited = waitedFor.map(\.standardizedFileURL)
        let first = waited.compactMap { want in rooms.first { $0.standardizedFileURL == want } }
        return first + rooms.filter { room in !waited.contains(room.standardizedFileURL) }
    }

    /// Asked before each room and before each picture, before any file is read or hashed (fix round 1). Never while a camera screen shows (the scan and placing need the iPad's whole
    /// attention), never in Low Power Mode, and never while the iPad is hot. Check Pictures still looks at whatever
    /// the look ahead didn't get to, as it always has.
    ///
    /// Task 88: while someone waits at Review Pictures, only a camera screen and a critical iPad (review G) hold the look. The screen itself always
    /// looked in Low Power Mode and on a warm iPad, and the person is waiting for exactly this.
    public static func mayLook(cameraRuns: Bool, lowPowerMode: Bool, heat: Heat, someoneWaits: Bool = false) -> Bool {
        guard !cameraRuns else { return false }
        // Review G: a critical iPad stops it even while someone waits.
        if someoneWaits { return heat != .critical }
        guard !lowPowerMode else { return false }
        switch heat {
        case .nominal, .fair: return true
        case .serious, .critical: return false
        }
    }

    /// Task 88: the checks are done with the picture: a person decided, a check found a person or text, or both checks
    /// found nothing. The places that open Review Pictures count the others as being checked. Task 107: it no longer
    /// decides a mark; every picture gets one at once (`PictureReview.defaultMark`).
    public static func hasItsAnswer(sha256: String, book: SyncPeopleBook) -> Bool {
        if book.decisions[sha256] != nil || book.verdicts[sha256] == .showsPeople || (book.textBoxCounts[sha256] ?? 0) > 0 { return true }
        return book.verdicts[sha256] != nil && book.textBoxCounts[sha256] != nil
    }

    /// A picture whose decision doesn't stand yet, with an answer of either check still missing. Task 88: a send
    /// decision the checks haven't confirmed gets its look too. Task 107: Done saves such a "send" for every unchecked
    /// picture nobody tapped, and it may upload meanwhile; a flag found before it does switches it to stay on this iPad.
    public static func needsALook(sha256: String, book: SyncPeopleBook) -> Bool {
        !book.decisionStands(sha256: sha256) && (book.verdicts[sha256] == nil || book.textBoxCounts[sha256] == nil)
    }

    /// Task 88 (bughunt-scan-ar.md, bug 3): loading the people model while a camera screen runs can stall the camera
    /// (the scan's "Processing room scan"), so its load starts only with the camera off.
    public static func startsThePeopleModelLoad(cameraRuns: Bool) -> Bool {
        !cameraRuns
    }

    /// Task 102. Build 97 on Eli's iPad: the people model's load failed once and that was final for the launch, so every
    /// picture became "couldn't check". A failed load is tried again at these moments.
    public enum PeopleModelMoment: String, CaseIterable, Sendable {
        case cameraStopped, passStarts, reviewPicturesOpened
    }

    /// Task 102: the people model's loads in one launch, the first included, so a load that can never work doesn't loop.
    public static let peopleModelLoadAttempts = 3

    /// Task 102: a failed load is tried again at `moment`, with no camera screen showing, while fewer than
    /// `peopleModelLoadAttempts` loads were started. Review should-fix 3: opening Review Pictures always gets its own try
    /// (a person's tap each time, so it can't loop), since the three loads by themselves can all go in the minute after a
    /// scan.
    public static func triesThePeopleModelAgain(at moment: PeopleModelMoment, failed: Bool, attempts: Int, cameraRuns: Bool) -> Bool {
        guard failed, !cameraRuns else { return false }
        return moment == .reviewPicturesOpened || attempts < peopleModelLoadAttempts
    }

    /// Task 102: the iPad gave up on the people model: Review Pictures' own try failed too. Only then do the places say
    /// the pictures couldn't be checked; before anyone opened Review Pictures, or while the model loads or will be tried
    /// again, they're being checked (review should-fix 3).
    public static func peopleModelGaveUp(loaded: Bool, failed: Bool, triedFromReviewPictures: Bool) -> Bool {
        !loaded && failed && triedFromReviewPictures
    }

    /// Second review minor 1: whether Review Pictures' try still stands after `moment`. Opening Review Pictures makes a
    /// try when it starts a load or a load runs (or is about to start, from its own check); a failed model with no new
    /// load (a camera screen shows) is no try. A load the iPad starts by itself (the camera stopping, a pass) is a new
    /// round, so "couldn't check" never speaks of an older Review Pictures try.
    public static func reviewPicturesTried(at moment: PeopleModelMoment, before: Bool, startedALoad: Bool, loaded: Bool, failed: Bool) -> Bool {
        guard moment == .reviewPicturesOpened else { return startedALoad ? false : before }
        if startedALoad { return true }
        return before || (!loaded && !failed)
    }

    /// Review minor 2: a check is going on, for the places' "Checking" line: a pass runs, the people model loads, or it
    /// failed and will be tried again (Review Pictures always tries). Only a model given up on stops it.
    public static func checkGoesOn(passRuns: Bool, modelLoads: Bool, modelFailed: Bool, gaveUp: Bool) -> Bool {
        passRuns || modelLoads || (modelFailed && !gaveUp)
    }

    /// Review should-fix 3: the iPad keeps the app alive for days, so a failed model's count starts again when the app
    /// comes back to the front after this long away.
    public static let freshLoadsAfterSecondsAway: Double = 300

    /// Review should-fix 3: nil when the app never left the front.
    public static func startsAFreshRoundOfLoads(secondsAway: Double?) -> Bool {
        guard let secondsAway else { return false }
        return secondsAway >= freshLoadsAfterSecondsAway
    }
}

/// Task 102, review must-fix 1: how long a pass has waited for the people model, without the time a camera screen showed.
/// The model's practice holds while the camera runs (`CameraOffGate`), so a scan of a few minutes must not use up the
/// longest wait: in Eli's build 97 flow it did, and Review Pictures then said "didn't finish checking" the moment it opened.
/// Second review minor 2: nor the time the app spent in the background (`AwayTime`), when the load is held too.
/// Second review minor 3: each load has its own wait; when the count of loads changes, the clock starts again.
public struct ModelWaitClock: Sendable {
    public private(set) var countedSeconds: Double = 0
    private var last: Date
    private var lastAwaySeconds: Double
    private var attempt: Int

    /// `awaySeconds`: `AwayTime.seconds(at:)` now; `attempt`: the loads started so far.
    public init(start: Date, awaySeconds: Double = 0, attempt: Int = 0) {
        last = start
        lastAwaySeconds = awaySeconds
        self.attempt = attempt
    }

    /// The time since the last tick counts unless a camera screen shows now, less the time the app was away meanwhile.
    /// A new load (`attempt` changed) starts the count again from now.
    public mutating func tick(now: Date, cameraRuns: Bool, awaySeconds: Double? = nil, attempt: Int? = nil) {
        let away = awaySeconds ?? lastAwaySeconds
        defer {
            last = now
            lastAwaySeconds = away
        }
        if let attempt, attempt != self.attempt {
            self.attempt = attempt
            countedSeconds = 0
            return
        }
        guard !cameraRuns else { return }
        countedSeconds += max(0, now.timeIntervalSince(last) - max(0, away - lastAwaySeconds))
    }

    public var isPastTheLongestWait: Bool {
        countedSeconds > PicturePrecheckRule.longestModelWaitSeconds
    }
}

/// Second review minor 2: how long the app has been in the background in all, the stretch going on now included. The
/// wait loops are held while the app is away, so the first look after coming back sees the whole gap; this is the part
/// of it that mustn't count.
public struct AwayTime: Sendable {
    private var finishedSeconds: Double = 0
    private var leftAt: Date?

    public init() {}

    /// The app went to the background. A second call before coming back keeps the first time.
    public mutating func left(at date: Date) {
        if leftAt == nil { leftAt = date }
    }

    /// Back at the front: how long this stretch away lasted, nil when the app wasn't away.
    @discardableResult
    public mutating func cameBack(at date: Date) -> Double? {
        guard let leftAt else { return nil }
        let stretch = max(0, date.timeIntervalSince(leftAt))
        finishedSeconds += stretch
        self.leftAt = nil
        return stretch
    }

    /// Every second away so far, at `now`.
    public func seconds(at now: Date) -> Double {
        finishedSeconds + (leftAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }
}
