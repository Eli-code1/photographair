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
    public enum Moment: String, CaseIterable, Sendable {
        case appOpened, appCameBack, cameraStopped
    }

    /// `ProcessInfo.ThermalState`, in the package's words.
    public enum Heat: Sendable {
        case nominal, fair, serious, critical
    }

    /// The pass itself (listing, hashing, the book) runs at the lowest priority there is, so it never slows the screens.
    public static let priority: TaskPriority = .background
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
    public static func runsAgain(momentsDuringThePass: Set<Moment>) -> Bool {
        momentsDuringThePass.contains(.cameraStopped)
    }

    /// Asked before each room and before each picture, before any file is read or hashed (fix round 1). Never while a camera screen shows (the scan and placing need the iPad's whole
    /// attention), never in Low Power Mode, and never while the iPad is hot. Check Pictures still looks at whatever
    /// the look ahead didn't get to, as it always has.
    public static func mayLook(cameraRuns: Bool, lowPowerMode: Bool, heat: Heat) -> Bool {
        guard !cameraRuns, !lowPowerMode else { return false }
        switch heat {
        case .nominal, .fair: return true
        case .serious, .critical: return false
        }
    }

    /// A picture nobody has decided about, with an answer of either check still missing.
    public static func needsALook(sha256: String, book: SyncPeopleBook) -> Bool {
        book.decisions[sha256] == nil && (book.verdicts[sha256] == nil || book.textBoxCounts[sha256] == nil)
    }
}
